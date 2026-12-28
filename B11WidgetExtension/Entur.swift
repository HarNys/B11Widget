import Foundation

struct Departure: Codable, Hashable {
    let aimed: Date
    let expected: Date
    let realtime: Bool
    let cancelled: Bool

    var delayMinutes: Int {
        Int((expected.timeIntervalSince(aimed) / 60).rounded())
    }
}

struct Disruption: Codable, Hashable {
    let id: String
    let summary: String
    /// Full message text, including Ruter's advice when there is any.
    let details: String?
}

struct Board: Codable {
    let departures: [Departure]
    let disruptions: [Disruption]
    /// Set when something in Entur's answer is missing or unreadable, saying what.
    var problem: String?
}

enum EnturError: LocalizedError {
    case badStatus(Int)
    case unknownStop
    /// Entur reported errors instead of an answer.
    case failed([String])

    var errorDescription: String? {
        switch self {
        case .badStatus(let status): "Entur answered with an error (HTTP \(status))"
        case .unknownStop: "Entur doesn't know this stop"
        case .failed: "Entur couldn't look up the departures"
        }
    }
}

enum Entur {
    static let stopPlaceId = "NSR:StopPlace:58377" // Lysaker brygge
    static let lineId = "RUT:Line:3811"            // B11 Lysaker - Nesoddtangen

    private static let endpoint = URL(string: "https://api.entur.io/journey-planner/v3/graphql")!
    private static let clientName = "harrynystad-b11widget"

    private static let query = """
    query($stop: String!, $line: ID!) {
      line(id: $line) {
        situations { ...situation }
      }
      stopPlace(id: $stop) {
        estimatedCalls(numberOfDepartures: 10, timeRange: 86400, whiteListed: { lines: [$line] }) {
          aimedDepartureTime
          expectedDepartureTime
          realtime
          cancellation
          situations { ...situation }
        }
      }
    }

    fragment situation on PtSituationElement {
      id
      summary { value language }
      description { value language }
      advice { value language }
      validityPeriod { startTime endTime }
    }
    """

    /// Fetches the board, logging anything that goes wrong.
    static func fetchBoard() async throws -> Board {
        do {
            let board = try board(from: await fetchData(), at: .now)
            if let problem = board.problem { ErrorLog.write(problem) }
            return board
        } catch {
            ErrorLog.write("\(message(for: error)): \(error)")
            throw error
        }
    }

    /// What to tell the user about an error from `fetchBoard()`.
    static func message(for error: Error) -> String {
        switch error {
        case let error as EnturError: error.localizedDescription
        case is DecodingError: "Couldn't read Entur's answer"
        default: "Couldn't reach Entur"
        }
    }

    private static func fetchData() async throws -> Data {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(clientName, forHTTPHeaderField: "ET-Client-Name")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query,
            "variables": ["stop": stopPlaceId, "line": lineId],
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw EnturError.badStatus(http.statusCode) }
        return data
    }

    /// Reads Entur's answer as it applies at `now`. Doesn't touch the network.
    static func board(from data: Data, at now: Date) throws -> Board {
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let errors = (decoded.errors ?? []).map(\.message)
        // Both an unknown stop and a failed lookup give HTTP 200 and no stop place. Only a failure has errors.
        guard let data = decoded.data else { throw EnturError.failed(errors) }
        if data.stopPlace == nil && errors.isEmpty { throw EnturError.unknownStop }
        let calls = data.stopPlace?.estimatedCalls ?? []
        let iso = ISO8601DateFormatter()

        var unreadable: [String] = []
        let departures: [Departure] = calls.compactMap { call in
            guard let aimed = iso.date(from: call.aimedDepartureTime),
                  let expected = iso.date(from: call.expectedDepartureTime) else {
                unreadable.append("\(call.aimedDepartureTime) / \(call.expectedDepartureTime)")
                return nil
            }
            return Departure(
                aimed: aimed,
                expected: expected,
                realtime: call.realtime,
                cancelled: call.cancellation
            )
        }

        var problems: [String] = []
        if !unreadable.isEmpty {
            let count = unreadable.count == 1 ? "1 departure" : "\(unreadable.count) departures"
            problems.append("Couldn't read the time of \(count): " + unreadable.joined(separator: ", "))
        }
        if !errors.isEmpty {
            let what = data.stopPlace == nil ? "Entur couldn't look up the departures" : "Entur reported an error"
            problems.append("\(what): " + errors.joined(separator: ", "))
        }

        // Line-wide messages plus ones attached to individual sailings, deduplicated.
        var seen = Set<String>()
        let situations = (data.line?.situations ?? []) + calls.flatMap { $0.situations ?? [] }
        let disruptions: [Disruption] = situations.compactMap { situation in
            guard seen.insert(situation.id).inserted else { return nil }
            if let end = situation.validityPeriod?.endTime.flatMap(iso.date(from:)), end < now { return nil }
            if let start = situation.validityPeriod?.startTime.flatMap(iso.date(from:)),
               start > now.addingTimeInterval(86400) { return nil }
            let details = [preferredText(situation.description), preferredText(situation.advice)]
                .compactMap { $0 }
                .joined(separator: "\n")
            guard let summary = preferredText(situation.summary) else { return nil }
            return Disruption(id: situation.id, summary: summary, details: details.isEmpty ? nil : details)
        }

        // A failed lookup can still come with messages for the line, which are worth showing.
        if data.stopPlace == nil && disruptions.isEmpty { throw EnturError.failed(errors) }
        return Board(departures: departures, disruptions: disruptions,
                     problem: problems.isEmpty ? nil : problems.joined(separator: "\n"))
    }

    /// English if available, otherwise the first language. Entur sends empty strings for missing texts.
    private static func preferredText(_ texts: [Response.Situation.Text]?) -> String? {
        let filled = (texts ?? []).filter { !$0.value.isEmpty }
        return (filled.first { $0.language == "en" } ?? filled.first)?.value
    }

    private struct Response: Decodable {
        struct DataField: Decodable {
            let line: Line?
            let stopPlace: StopPlace?
        }
        struct Line: Decodable { let situations: [Situation]? }
        struct StopPlace: Decodable { let estimatedCalls: [Call] }
        struct Situation: Decodable {
            struct Text: Decodable {
                let value: String
                let language: String?
            }
            struct Validity: Decodable {
                let startTime: String?
                let endTime: String?
            }
            let id: String
            let summary: [Text]?
            let description: [Text]?
            let advice: [Text]?
            let validityPeriod: Validity?
        }
        struct Call: Decodable {
            let aimedDepartureTime: String
            let expectedDepartureTime: String
            let realtime: Bool
            let cancellation: Bool
            let situations: [Situation]?
        }
        struct ResponseError: Decodable { let message: String }
        let data: DataField?
        let errors: [ResponseError]?
    }
}

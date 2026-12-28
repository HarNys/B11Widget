import XCTest

final class EnturTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-28T15:00:00+01:00")!

    // MARK: Saved responses

    func testReadsSavedBoard() throws {
        let board = try Entur.board(from: saved("board"), at: now)

        XCTAssertEqual(board.departures.count, 9)
        XCTAssertEqual(board.departures.first?.aimed, now.addingTimeInterval(19 * 60))
        XCTAssertNil(board.problem)
        // The same message is on the line and on every sailing.
        XCTAssertEqual(board.disruptions.map(\.summary), ["Ruteendring i juleferien"])
    }

    func testSavedMessageIsGoneAfterItExpires() throws {
        let later = now.addingTimeInterval(7 * 86400)
        XCTAssertEqual(try Entur.board(from: saved("board"), at: later).disruptions, [])
    }

    func testUnknownStopIsAnError() throws {
        XCTAssertThrowsError(try Entur.board(from: saved("unknown-stop"), at: now)) { error in
            guard case EnturError.unknownStop = error else { return XCTFail("\(error)") }
            XCTAssertEqual(Entur.message(for: error), "Entur doesn't know this stop")
        }
    }

    // MARK: Departures

    func testNoSailingsIsAnEmptyBoard() throws {
        let board = try read(calls: [])
        XCTAssertEqual(board.departures, [])
        XCTAssertNil(board.problem)
    }

    func testUnreadableTimeKeepsTheOtherDepartures() throws {
        let board = try read(calls: [call(aimed: "soon"), call()])
        XCTAssertEqual(board.departures.count, 1)
        XCTAssertEqual(board.problem,
                       "Couldn't read the time of 1 departure: soon / 2026-12-28T15:19:00+01:00")
    }

    func testOnlyUnreadableTimesIsAnError() {
        XCTAssertThrowsError(try read(calls: [call(aimed: "soon"), call(aimed: "later")])) { error in
            guard case EnturError.unreadableTimes = error else { return XCTFail("\(error)") }
            XCTAssertTrue(Entur.message(for: error).hasPrefix("Couldn't read the time of 2 departures"))
        }
    }

    func testAnswerWithoutDataIsAnError() {
        let data = Data(#"{"data": null, "errors": [{"message": "Bad query"}]}"#.utf8)
        XCTAssertThrowsError(try Entur.board(from: data, at: now)) { error in
            XCTAssertEqual(Entur.message(for: error), "Couldn't read Entur's answer")
        }
    }

    // MARK: Messages

    func testMessageValidity() throws {
        let board = try read(situations: [
            situation("expired", start: "2026-12-01T00:00:00+01:00", end: "2026-12-28T14:59:00+01:00"),
            situation("current", start: "2026-12-01T00:00:00+01:00", end: "2026-12-28T15:01:00+01:00"),
            situation("within a day", start: "2026-12-29T14:59:00+01:00"),
            situation("later", start: "2026-12-29T15:01:00+01:00"),
            situation("open-ended"),
        ])
        XCTAssertEqual(board.disruptions.map(\.id), ["current", "within a day", "open-ended"])
    }

    func testMessagesAreDeduplicatedAcrossLineAndSailings() throws {
        let board = try read(
            situations: [situation("a")],
            calls: [call(situations: [situation("a"), situation("b")]), call(situations: [situation("b")])]
        )
        XCTAssertEqual(board.disruptions.map(\.id), ["a", "b"])
    }

    func testPrefersEnglishAndSkipsEmptyTexts() throws {
        let board = try read(situations: [
            situation("both", summary: [("Norsk", "no"), ("English", "en")]),
            situation("empty English", summary: [("Norsk", "no"), ("", "en")]),
            situation("no text", summary: [("", nil)]),
        ])
        XCTAssertEqual(board.disruptions.map(\.summary), ["English", "Norsk"])
        XCTAssertEqual(board.disruptions.map(\.details), [nil, nil])
    }

    // MARK: Helpers

    private func saved(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func read(situations: [[String: Any]] = [], calls: [[String: Any]] = []) throws -> Board {
        let answer = ["data": ["line": ["situations": situations], "stopPlace": ["estimatedCalls": calls]]]
        return try Entur.board(from: JSONSerialization.data(withJSONObject: answer), at: now)
    }

    private func call(aimed: String = "2026-12-28T15:19:00+01:00",
                      situations: [[String: Any]] = []) -> [String: Any] {
        ["aimedDepartureTime": aimed, "expectedDepartureTime": "2026-12-28T15:19:00+01:00",
         "realtime": true, "cancellation": false, "situations": situations]
    }

    private func situation(_ id: String, summary: [(String, String?)] = [("Message", "en")],
                           start: String? = nil, end: String? = nil) -> [String: Any] {
        ["id": id,
         "summary": summary.map { ["value": $0.0, "language": $0.1 as Any? ?? NSNull()] },
         "validityPeriod": ["startTime": start as Any? ?? NSNull(), "endTime": end as Any? ?? NSNull()]]
    }
}

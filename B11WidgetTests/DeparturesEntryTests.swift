import WidgetKit
import XCTest

final class DeparturesEntryTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private let sizes: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
    private let fog = Disruption(id: "fog", summary: "Fog", details: "Expect delays")
    private let ice = Disruption(id: "ice", summary: "Ice", details: nil)

    // MARK: Countdown

    func testCountdownWording() throws {
        let wordings: [(seconds: TimeInterval, text: String)] = [
            (1, "Now"), (59, "Now"), (60, "1 min"), (119, "1 min"), (59 * 60, "59 min"),
            (60 * 60, "1 h"), (61 * 60, "1 h 1 min"), (120 * 60, "2 h"), (135 * 60, "2 h 15 min"),
        ]
        for (seconds, text) in wordings {
            let sailing = Departure(aimed: now + seconds, expected: now + seconds, realtime: true, cancelled: false)
            XCTAssertEqual(try next(entry([sailing])).countdown, text)
            XCTAssertEqual(try rows(entry([sailing])).first?.status, text)
        }
    }

    func testCountdownFollowsTheDelay() throws {
        XCTAssertEqual(try next(entry([sailing(10, late: 5)])).countdown, "15 min")
    }

    // MARK: Status

    func testSmallStatus() throws {
        XCTAssertEqual(try next(entry([sailing(10)])).status, "\(time(10)) · live")
        XCTAssertEqual(try next(entry([sailing(10, live: false)])).status, "\(time(10)) · scheduled")
        XCTAssertEqual(try next(entry([sailing(10, late: 5)])).status, "\(time(15)) · 5 min late")
        // Early boats aren't called late.
        XCTAssertEqual(try next(entry([sailing(10, late: -2)])).status, "\(time(8)) · live")
    }

    func testRowStatus() throws {
        let rows = try rows(entry([sailing(10), sailing(20, late: 5), sailing(30, live: false), sailing(40, late: -2)]))
        XCTAssertEqual(rows.map(\.time), [time(10), time(25), time(30), time(38)])
        XCTAssertEqual(rows.map(\.delay), [nil, "+5", nil, nil])
        XCTAssertEqual(rows.map(\.live), [true, true, false, true])
        XCTAssertEqual(rows.map(\.cancelled), [false, false, false, false])
    }

    // MARK: Cancelled sailings

    func testSmallSkipsCancelledSailingsAndNamesThem() throws {
        let next = try next(entry([sailing(10, late: 3, cancelled: true), sailing(20, cancelled: true),
                                   sailing(30), sailing(40)]))
        XCTAssertEqual(next.countdown, "30 min")
        // Named by the timetable, not the expected time.
        XCTAssertEqual(next.note, .cancelled("\(time(10)), \(time(20)) cancelled"))
    }

    func testSmallNamesTheNextTwoThatSail() throws {
        let next = try next(entry([sailing(10), sailing(20, cancelled: true), sailing(30, late: 2), sailing(40), sailing(50)]))
        XCTAssertEqual(next.note, .later("Then \(time(32)), \(time(40))"))
    }

    func testLastSailingHasNoNote() throws {
        XCTAssertNil(try next(entry([sailing(10)])).note)
        XCTAssertNil(try next(entry([sailing(10), sailing(20, cancelled: true)])).note)
    }

    func testOnlyCancelledSailings() throws {
        let entry = entry([sailing(10, cancelled: true), sailing(20, cancelled: true)])
        XCTAssertEqual(entry.content(for: .systemSmall), .departures(.allCancelled, banner: nil))
        XCTAssertEqual(try rows(entry).map(\.status), ["Cancelled", "Cancelled"])
        XCTAssertEqual(try rows(entry).map(\.cancelled), [true, true])
    }

    // MARK: Rows

    func testBannerTakesOneRow() throws {
        let many = (1...10).map { sailing($0 * 10) }
        XCTAssertEqual(try rows(entry(many), .systemMedium).count, 4)
        XCTAssertEqual(try rows(entry(many), .systemLarge).count, 8)
        XCTAssertEqual(try rows(entry(many, disruptions: [fog, ice]), .systemMedium).count, 3)
        XCTAssertEqual(try rows(entry(many, disruptions: [fog, ice]), .systemLarge).count, 7)
    }

    func testBannerCountsTheOtherMessages() {
        for size in sizes {
            XCTAssertEqual(entry([], disruptions: [fog]).content(for: size), .departures(.noMoreToday, banner: "Fog"))
            XCTAssertEqual(entry([], disruptions: [fog, ice]).content(for: size),
                           .departures(.noMoreToday, banner: "Fog (+1 more)"))
        }
    }

    // MARK: Empty and error states

    func testNoMoreSailings() {
        for size in sizes {
            XCTAssertEqual(entry([]).content(for: size), .departures(.noMoreToday, banner: nil))
        }
    }

    func testErrorTakesThePlaceOfTheDepartures() {
        for size in sizes {
            let entry = entry([], disruptions: [fog], error: "Offline", problem: "Unreadable", panel: .problem)
            XCTAssertEqual(entry.content(for: size), .departures(.error("Offline"), banner: "Fog"))
            XCTAssertNil(entry.headerProblem)
        }
    }

    func testProblemWithoutDeparturesIsNotNoMoreSailings() {
        for size in sizes {
            let entry = entry([], problem: "Unreadable", panel: .problem)
            XCTAssertEqual(entry.content(for: size), .departures(.error("Unreadable"), banner: nil))
            XCTAssertNil(entry.headerProblem)
        }
    }

    // MARK: Panels

    func testProblemBesideDeparturesOpensFromTheHeader() throws {
        let closed = entry([sailing(10)], problem: "Unreadable")
        XCTAssertEqual(closed.headerProblem, "Unreadable")
        XCTAssertEqual(try rows(closed).count, 1)
        for size in sizes {
            XCTAssertEqual(entry([sailing(10)], problem: "Unreadable", panel: .problem).content(for: size),
                           .problem("Unreadable"))
        }
    }

    func testMessagesPanel() {
        for size in sizes {
            XCTAssertEqual(entry([sailing(10)], disruptions: [fog, ice], panel: .messages).content(for: size),
                           .messages([fog, ice]))
        }
    }

    func testPanelWithNothingToShowGivesTheDepartures() throws {
        XCTAssertEqual(try rows(entry([sailing(10)], panel: .messages)).count, 1)
        XCTAssertEqual(try rows(entry([sailing(10)], panel: .problem)).count, 1)
    }

    // MARK: Helpers

    private struct UnexpectedContent: Error { let content: Content }

    private func entry(_ departures: [Departure], disruptions: [Disruption] = [], error: String? = nil,
                       problem: String? = nil, panel: Panel? = nil) -> DeparturesEntry {
        DeparturesEntry(date: now, departures: departures, disruptions: disruptions,
                        error: error, problem: problem, panel: panel)
    }

    private func sailing(_ minutes: Int, late: Int = 0, live: Bool = true, cancelled: Bool = false) -> Departure {
        Departure(aimed: minute(minutes), expected: minute(minutes + late), realtime: live, cancelled: cancelled)
    }

    private func minute(_ minutes: Int) -> Date { now + TimeInterval(minutes * 60) }

    private func time(_ minutes: Int) -> String { minute(minutes).formatted(date: .omitted, time: .shortened) }

    private func next(_ entry: DeparturesEntry) throws -> NextSailing {
        guard case .departures(.next(let sailing), _) = entry.content(for: .systemSmall) else {
            throw UnexpectedContent(content: entry.content(for: .systemSmall))
        }
        return sailing
    }

    private func rows(_ entry: DeparturesEntry, _ family: WidgetFamily = .systemMedium) throws -> [SailingRow] {
        guard case .departures(.list(let rows), _) = entry.content(for: family) else {
            throw UnexpectedContent(content: entry.content(for: family))
        }
        return rows
    }
}

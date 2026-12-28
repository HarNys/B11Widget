import XCTest

final class BoardStoreTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)
    private let suite = "BoardStoreTests"
    private var defaults: UserDefaults!
    private var fetches = 0

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Fresh

    func testFetchedBoardIsShownAsIs() async {
        let loaded = await online(at: 0)
        let content = loaded.content(at: now)
        XCTAssertEqual(content.board.departures.count, 2)
        XCTAssertEqual(content.board.departures.first?.realtime, true)
        XCTAssertNil(content.board.problem)
        XCTAssertNil(content.error)
        XCTAssertEqual(loaded.nextRefresh(after: now), minute(10))
    }

    func testFetchedMessagesAreShown() async {
        let loaded = await load(at: 0) { Board(departures: self.board(sailings: [30]).departures, disruptions: [self.fog]) }
        XCTAssertEqual(loaded.content(at: now).board.disruptions, [fog])
    }

    func testPartlyReadableBoardReplacesTheSavedOne() async {
        _ = await online(at: 0)
        let partial = Board(departures: board(sailings: [45]).departures, disruptions: [], problem: "1 unreadable")
        let content = await load(at: 10) { partial }.content(at: minute(10))
        XCTAssertEqual(content.board.departures, partial.departures)
        XCTAssertEqual(content.board.problem, "1 unreadable")
    }

    func testClickReusesBoardWithoutPostponingTheRefresh() async {
        _ = await online(at: 0)
        let loaded = await online(at: 8, reuseLast: true)
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(loaded.nextRefresh(after: minute(8)), minute(10))
    }

    func testClickOnOverdueBoardRefreshesSoon() async {
        _ = await online(at: 0)
        let loaded = await online(at: 14, reuseLast: true)
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(loaded.nextRefresh(after: minute(14)), minute(15))
    }

    func testRefreshWithoutClickAlwaysFetches() async {
        _ = await online(at: 0)
        _ = await online(at: 1)
        XCTAssertEqual(fetches, 2)
    }

    // MARK: Stale

    func testClickOnStaleBoardFetches() async {
        _ = await online(at: 0)
        let loaded = await online(at: 15, reuseLast: true)
        XCTAssertEqual(fetches, 2)
        XCTAssertEqual(loaded.fetched, minute(15))
    }

    func testDepartedSailingsAreLeftOut() async {
        let loaded = await online(at: 0)
        XCTAssertEqual(loaded.content(at: minute(31)).board.departures.count, 1)
    }

    // MARK: Offline

    func testOfflineShowsSavedDeparturesWithTheirTime() async throws {
        _ = await online(at: 0)
        let loaded = await offline(at: 20)
        let content = loaded.content(at: minute(20))
        XCTAssertNil(content.error)
        XCTAssertEqual(content.board.departures.map(\.realtime), [false, false])
        let time = now.formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(content.board.problem, "Couldn't reach Entur. Showing departures from \(time)")
        XCTAssertEqual(loaded.nextRefresh(after: minute(20)), minute(25))
    }

    func testOfflineKeepsDelaysAndCancellations() async {
        func sailings(realtime: Bool) -> [Departure] {
            [Departure(aimed: minute(30), expected: minute(35), realtime: realtime, cancelled: false),
             Departure(aimed: minute(60), expected: minute(60), realtime: realtime, cancelled: true)]
        }
        _ = await load(at: 0) { Board(departures: sailings(realtime: true), disruptions: []) }
        let loaded = await offline(at: 20)
        XCTAssertEqual(loaded.content(at: minute(20)).board.departures, sailings(realtime: false))
    }

    func testDepartedSailingsAreLeftOutOffline() async {
        _ = await online(at: 0)
        let loaded = await offline(at: 20)
        XCTAssertEqual(loaded.content(at: minute(31)).board.departures.map(\.expected), [minute(90)])
    }

    func testClickWhileOfflineKeepsTheError() async {
        _ = await online(at: 0)
        _ = await offline(at: 20)
        let loaded = await online(at: 21, reuseLast: true)
        XCTAssertEqual(fetches, 2)
        XCTAssertNotNil(loaded.content(at: minute(21)).board.problem)
    }

    func testRepeatedFailuresDoNotMakeSavedDeparturesNewer() async {
        _ = await online(at: 0)
        _ = await offline(at: 30)
        let loaded = await offline(at: 58)
        let content = loaded.content(at: minute(60))
        XCTAssertEqual(content.board.departures, [])
        XCTAssertEqual(content.error, "Couldn't reach Entur")
    }

    func testSavedDeparturesExpireBetweenRefreshes() async {
        _ = await online(at: 0)
        let loaded = await offline(at: 58)
        XCTAssertNil(loaded.content(at: minute(59)).error)
        XCTAssertEqual(loaded.content(at: minute(60)).error, "Couldn't reach Entur")
    }

    func testOfflineWithNothingSavedIsAnError() async {
        let loaded = await offline(at: 0)
        XCTAssertEqual(loaded.content(at: now).error, "Couldn't reach Entur")
        XCTAssertEqual(loaded.nextRefresh(after: now), minute(5))
    }

    func testOfflineAfterTheLastSavedSailingIsAnError() async {
        _ = await load(at: 0) { self.board(sailings: [10]) }
        let loaded = await offline(at: 20)
        XCTAssertEqual(loaded.content(at: minute(20)).error, "Couldn't reach Entur")
    }

    func testWorksAgainWhenBackOnline() async {
        _ = await online(at: 0)
        _ = await offline(at: 20)
        let loaded = await online(at: 25)
        XCTAssertNil(loaded.content(at: minute(25)).board.problem)
        XCTAssertEqual(loaded.fetched, minute(25))
    }

    // MARK: Failed lookup

    func testFailedLookupKeepsSavedDeparturesAndNewMessages() async {
        _ = await online(at: 0)
        let loaded = await load(at: 10) { self.failedLookup }
        let content = loaded.content(at: minute(10))
        XCTAssertEqual(content.board.departures.count, 2)
        XCTAssertEqual(content.board.disruptions, failedLookup.disruptions)
        XCTAssertEqual(content.board.problem?.hasPrefix("Lookup failed. Showing departures from"), true)
        XCTAssertEqual(loaded.nextRefresh(after: minute(10)), minute(15))
    }

    func testFailedLookupWithNothingSavedKeepsItsProblem() async {
        let loaded = await load(at: 0) { self.failedLookup }
        XCTAssertEqual(loaded.content(at: now).board.problem, "Lookup failed")
        XCTAssertEqual(loaded.nextRefresh(after: now), minute(5))
    }

    func testNewMessagesOutliveSavedDepartures() async {
        _ = await online(at: 0)
        let loaded = await load(at: 58) { self.failedLookup }
        let content = loaded.content(at: minute(60))
        XCTAssertEqual(content.board.departures, [])
        XCTAssertEqual(content.error, "Lookup failed")
        XCTAssertEqual(content.board.disruptions, failedLookup.disruptions)

        let retry = await offline(at: 63)
        XCTAssertEqual(retry.content(at: minute(63)).error, "Couldn't reach Entur")
        XCTAssertEqual(retry.content(at: minute(63)).board.disruptions, failedLookup.disruptions)
        XCTAssertEqual(retry.content(at: minute(118)).board.disruptions, [])
    }

    // MARK: Several widget sizes at once

    func testFailureDoesNotReplaceBoardFetchedMeanwhile() async {
        _ = await online(at: 0)
        // The other size starts slightly earlier and finishes first.
        let loaded = await load(at: 10) {
            _ = await self.online(at: 9.99)
            throw URLError(.timedOut)
        }
        XCTAssertNil(loaded.content(at: minute(10)).board.problem)
        XCTAssertEqual(loaded.content(at: minute(10)).board.departures.first?.realtime, true)
        let clicked = await online(at: 11, reuseLast: true)
        XCTAssertNil(clicked.content(at: minute(11)).board.problem)
    }

    func testFailedLookupDoesNotReplaceBoardFetchedMeanwhile() async {
        let loaded = await load(at: 10) {
            _ = await self.online(at: 9.99)
            return self.failedLookup
        }
        XCTAssertNil(loaded.content(at: minute(10)).board.problem)
    }

    // MARK: Helpers

    private let fog = Disruption(id: "1", summary: "Fog", details: nil)

    private var failedLookup: Board {
        Board(departures: [], disruptions: [fog], problem: "Lookup failed")
    }

    private func minute(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    private func board(sailings: [Double]) -> Board {
        Board(departures: sailings.map {
            Departure(aimed: minute($0), expected: minute($0), realtime: true, cancelled: false)
        }, disruptions: [])
    }

    private func online(at minutes: Double, reuseLast: Bool = false) async -> LoadedBoard {
        await load(at: minutes, reuseLast: reuseLast) { self.board(sailings: [30, 90]) }
    }

    private func offline(at minutes: Double) async -> LoadedBoard {
        await load(at: minutes) { throw URLError(.notConnectedToInternet) }
    }

    private func load(at minutes: Double, reuseLast: Bool = false,
                      fetch: @escaping () async throws -> Board) async -> LoadedBoard {
        await BoardStore(defaults: defaults, fetch: {
            self.fetches += 1
            return try await fetch()
        }).load(reuseLast: reuseLast, at: minute(minutes))
    }
}

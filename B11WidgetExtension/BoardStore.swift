import Foundation

/// Fetches the board and remembers it. The only place that decides how old a board may be.
struct BoardStore {
    /// How long saved departures and messages can stand in for ones that couldn't be fetched.
    static let maxAge: TimeInterval = 60 * 60
    /// How long a click can reuse the last board. Longer than the refresh interval, since macOS can refresh late.
    static let maxReuseAge: TimeInterval = 15 * 60
    static let refreshInterval: TimeInterval = 10 * 60
    static let retryInterval: TimeInterval = 5 * 60

    var defaults = UserDefaults.standard
    var fetch: () async throws -> Board = Entur.fetchBoard

    /// The board to show at `now`. With `reuseLast`, a recent board is used without waiting for the network.
    func load(reuseLast: Bool = false, at now: Date = .now) async -> LoadedBoard {
        if reuseLast, let last = saved(at: now), Self.age(of: last.attempted, at: now) < Self.maxReuseAge {
            return last
        }

        let before = saved(at: now)?.fetched
        let result: LoadedBoard
        do {
            let board = try await fetch()
            if board.departures.isEmpty, let problem = board.problem,
               let last = saved(at: now), last.hasDepartures(at: now) {
                if last.isNewer(than: before) { return last }
                // Only the messages arrived, so keep the last departures.
                result = LoadedBoard(board: Board(departures: last.board.departures, disruptions: board.disruptions),
                                     fetched: last.fetched, messagesFetched: now, attempted: now, failure: problem)
            } else {
                result = LoadedBoard(board: board, fetched: now, messagesFetched: now, attempted: now)
            }
        } catch {
            let failure = Entur.message(for: error)
            guard let last = saved(at: now) else {
                return LoadedBoard(board: Board(departures: [], disruptions: []),
                                   fetched: now, messagesFetched: now, attempted: now, failure: failure)
            }
            if last.isNewer(than: before) { return last }
            result = LoadedBoard(board: last.board, fetched: last.fetched, messagesFetched: last.messagesFetched,
                                 attempted: now, failure: failure)
        }
        defaults.set(try? JSONEncoder().encode(result), forKey: "board")
        return result
    }

    /// The last board, if any of it is still recent enough to show.
    private func saved(at now: Date) -> LoadedBoard? {
        guard let data = defaults.data(forKey: "board"),
              let last = try? JSONDecoder().decode(LoadedBoard.self, from: data),
              Self.age(of: last.messagesFetched, at: now) < Self.maxAge else { return nil }
        return last
    }

    /// Never negative, so a changed clock can't make a board look new forever.
    fileprivate static func age(of date: Date, at now: Date) -> TimeInterval {
        abs(now.timeIntervalSince(date))
    }
}

/// A board and how it was obtained.
struct LoadedBoard: Codable {
    let board: Board
    /// When the departures came from Entur.
    let fetched: Date
    /// When the messages came from Entur. Later than `fetched` if the departures were missing that time.
    let messagesFetched: Date
    /// When we last asked Entur, whether or not it worked.
    let attempted: Date
    /// Why the departures are older than the last attempt.
    var failure: String?

    /// Whether another widget size fetched this since `before`. The sizes refresh at the same time and share the board.
    fileprivate func isNewer(than before: Date?) -> Bool {
        failure == nil && fetched != before
    }

    /// Whether there are departures ahead that are recent enough to show in place of missing ones.
    fileprivate func hasDepartures(at date: Date) -> Bool {
        BoardStore.age(of: fetched, at: date) < BoardStore.maxAge && board.departures.contains { $0.expected > date }
    }

    /// When to ask Entur again. Counted from the last attempt, so that clicks don't postpone it.
    func nextRefresh(after now: Date) -> Date {
        let failed = failure != nil || (board.departures.isEmpty && board.problem != nil)
        let due = attempted.addingTimeInterval(failed ? BoardStore.retryInterval : BoardStore.refreshInterval)
        // Not at once, because a refresh right after a click reuses the same board.
        return max(due, now.addingTimeInterval(60))
    }

    /// What to show at `date`: the departures still ahead, or an error in place of them.
    func content(at date: Date) -> (board: Board, error: String?) {
        let ahead = board.departures.filter { $0.expected > date }
        guard let failure else {
            return (Board(departures: ahead, disruptions: board.disruptions, problem: board.problem), nil)
        }
        let disruptions = BoardStore.age(of: messagesFetched, at: date) < BoardStore.maxAge ? board.disruptions : []
        guard hasDepartures(at: date) else {
            return (Board(departures: [], disruptions: disruptions), failure)
        }
        // Saved times are no longer live.
        let departures = ahead.map {
            Departure(aimed: $0.aimed, expected: $0.expected, realtime: false, cancelled: $0.cancelled)
        }
        let time = fetched.formatted(date: .omitted, time: .shortened)
        let problem = ["\(failure). Showing departures from \(time)", board.problem]
            .compactMap { $0 }.joined(separator: "\n")
        return (Board(departures: departures, disruptions: disruptions, problem: problem), nil)
    }
}

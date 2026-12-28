import AppIntents
import Foundation
import WidgetKit

/// Switches one widget size between departures and the full disruption messages.
struct ShowMessagesIntent: AppIntent {
    static let title: LocalizedStringResource = "Show B11 messages"
    static let isDiscoverable = false

    @Parameter(title: "Widget size") var family: Int
    @Parameter(title: "Show") var show: Bool

    init() {}

    init(family: WidgetFamily, show: Bool) {
        self.family = family.rawValue
        self.show = show
    }

    func perform() async throws -> some IntentResult {
        WidgetState.setMessages(shown: show, family: family)
        return .result()
    }
}

enum WidgetState {
    /// Messages close by themselves so the widget doesn't stay stuck without departures.
    private static let messageDuration: TimeInterval = 2 * 60
    private static let defaults = UserDefaults.standard

    private struct CachedBoard: Codable {
        let board: Board
        let fetched: Date
    }

    static func setMessages(shown: Bool, family: Int) {
        let now = Date()
        defaults.set(shown ? now.addingTimeInterval(messageDuration) : nil, forKey: "messagesUntil.\(family)")
        defaults.set(now, forKey: "lastToggle")
    }

    static func messagesShownUntil(family: WidgetFamily) -> Date {
        defaults.object(forKey: "messagesUntil.\(family.rawValue)") as? Date ?? .distantPast
    }

    static func cache(_ board: Board) {
        defaults.set(try? JSONEncoder().encode(CachedBoard(board: board, fetched: .now)), forKey: "board")
    }

    /// The last board, but only right after a click, so that toggling doesn't wait for the network.
    static func boardForToggle() -> Board? {
        guard let toggled = defaults.object(forKey: "lastToggle") as? Date,
              abs(toggled.timeIntervalSinceNow) < 5,
              let data = defaults.data(forKey: "board"),
              let cached = try? JSONDecoder().decode(CachedBoard.self, from: data),
              abs(cached.fetched.timeIntervalSinceNow) < 15 * 60 else { return nil }
        return cached.board
    }
}

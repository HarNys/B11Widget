import Foundation
import WidgetKit

/// Text that can temporarily take the place of the departures.
enum Panel: String {
    case messages, problem
}

/// The board at a given minute. Decides what the widget shows, so that the view only has to draw it.
struct DeparturesEntry: TimelineEntry {
    let date: Date
    let departures: [Departure]
    let disruptions: [Disruption]
    /// Why there is nothing to show.
    let error: String?
    /// What is missing from the departures or messages.
    var problem: String?
    var panel: Panel?
}

extension DeparturesEntry {
    init(_ loaded: LoadedBoard, at date: Date, panel: Panel? = nil) {
        let (board, error) = loaded.content(at: date)
        self.init(date: date, departures: board.departures, disruptions: board.disruptions,
                  error: error, problem: board.problem, panel: panel)
    }
}

/// What one widget size shows under the header.
enum Content: Equatable {
    /// Full text of every message.
    case messages([Disruption])
    case problem(String)
    case departures(Sailings, banner: String?)
}

enum Sailings: Equatable {
    case error(String)
    case noMoreToday
    case allCancelled
    /// The small widget counts down to one sailing.
    case next(NextSailing)
    case list([SailingRow])
}

struct NextSailing: Equatable {
    enum Note: Equatable {
        case cancelled(String)
        case later(String)
    }

    let countdown: String
    let status: String
    /// Cancelled sailings before this one, or else the ones after it.
    let note: Note?
}

struct SailingRow: Equatable, Identifiable {
    let id: Departure
    let time: String
    let delay: String?
    let live: Bool
    let cancelled: Bool
    let status: String
}

extension DeparturesEntry {
    /// Shown in place of the departures. Without any, a problem means we can't say there are no more sailings.
    private var blockingError: String? { error ?? (departures.isEmpty ? problem : nil) }

    /// A problem that has room beside the departures, behind the symbol in the header.
    var headerProblem: String? { blockingError == nil ? problem : nil }

    func content(for family: WidgetFamily) -> Content {
        if panel == .messages && !disruptions.isEmpty { return .messages(disruptions) }
        if panel == .problem, let headerProblem { return .problem(headerProblem) }
        return .departures(sailings(for: family), banner: banner)
    }

    private var banner: String? {
        guard let first = disruptions.first else { return nil }
        let more = disruptions.count - 1
        return more > 0 ? "\(first.summary) (+\(more) more)" : first.summary
    }

    private func sailings(for family: WidgetFamily) -> Sailings {
        if let blockingError { return .error(blockingError) }
        if departures.isEmpty { return .noMoreToday }
        if family == .systemSmall { return nextSailing.map(Sailings.next) ?? .allCancelled }
        // The banner takes the place of one row.
        let rows = (family == .systemLarge ? 8 : 4) - (disruptions.isEmpty ? 0 : 1)
        return .list(departures.prefix(rows).map(row))
    }

    /// The next boat that actually sails, mentioning cancelled ones before it.
    private var nextSailing: NextSailing? {
        guard let index = departures.firstIndex(where: { !$0.cancelled }) else { return nil }
        let skipped = departures[..<index]
        let later = departures[(index + 1)...].filter { !$0.cancelled }
        var note: NextSailing.Note?
        if !skipped.isEmpty {
            note = .cancelled(skipped.map { time($0.aimed) }.joined(separator: ", ") + " cancelled")
        } else if !later.isEmpty {
            note = .later("Then " + later.prefix(2).map { time($0.expected) }.joined(separator: ", "))
        }
        return NextSailing(countdown: countdown(to: departures[index]), status: status(of: departures[index]), note: note)
    }

    private func row(for departure: Departure) -> SailingRow {
        SailingRow(id: departure,
                   time: time(departure.expected),
                   delay: departure.delayMinutes > 0 ? "+\(departure.delayMinutes)" : nil,
                   live: departure.realtime,
                   cancelled: departure.cancelled,
                   status: departure.cancelled ? "Cancelled" : countdown(to: departure))
    }

    private func countdown(to departure: Departure) -> String {
        let minutes = Int(departure.expected.timeIntervalSince(date) / 60)
        if minutes < 1 { return "Now" }
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    private func status(of departure: Departure) -> String {
        let time = time(departure.expected)
        if departure.delayMinutes > 0 { return "\(time) · \(departure.delayMinutes) min late" }
        return departure.realtime ? "\(time) · live" : "\(time) · scheduled"
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

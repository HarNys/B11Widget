import SwiftUI
import WidgetKit

struct DeparturesProvider: TimelineProvider {
    func placeholder(in context: Context) -> DeparturesEntry {
        DeparturesEntry(date: .now, departures: Self.sample, disruptions: [], error: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (DeparturesEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
            return
        }
        Task {
            let loaded = await BoardStore().load()
            completion(DeparturesEntry(loaded, at: .now))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DeparturesEntry>) -> Void) {
        Task {
            let now = Date()
            let loaded = await BoardStore().load(reuseLast: WidgetState.justClicked, at: now)
            let shown = WidgetState.panel(family: context.family)
            // One entry per minute so the countdown ticks between network refreshes.
            let start = Calendar.current.dateInterval(of: .minute, for: now)?.start ?? now
            let entries = (0..<15).map { offset in
                let date = start.addingTimeInterval(TimeInterval(offset * 60))
                return DeparturesEntry(loaded, at: date, panel: shown.flatMap { date < $0.until ? $0.panel : nil })
            }
            completion(Timeline(entries: entries, policy: .after(loaded.nextRefresh(after: now))))
        }
    }

    static let sample: [Departure] = [4, 23, 42, 61].map { minutes in
        let date = Date().addingTimeInterval(TimeInterval(minutes * 60))
        return Departure(aimed: date, expected: date, realtime: true, cancelled: false)
    }
}

struct DeparturesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DeparturesEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            switch entry.content(for: family) {
            case .messages(let disruptions): messages(disruptions)
            case .problem(let problem): panel { Text(problem) }
            case .departures(let sailings, let banner): departures(sailings, banner: banner)
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.0, green: 0.36, blue: 0.62),
                                    Color(red: 0.0, green: 0.22, blue: 0.42)],
                           startPoint: .top, endPoint: .bottom)
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func departures(_ sailings: Sailings, banner: String?) -> some View {
        if let banner {
            Button(intent: ShowPanelIntent(family: family, panel: .messages)) {
                disruptionBanner(banner)
            }
            .buttonStyle(.plain)
        }
        switch sailings {
        case .error(let error):
            Spacer()
            Label(error, systemImage: "wifi.exclamationmark")
                .font(.caption)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.secondary)
            Spacer()
        case .noMoreToday:
            Spacer()
            Text("No more sailings today")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        case .allCancelled:
            Spacer()
            Text("Upcoming sailings cancelled")
                .font(.caption.bold())
                .foregroundStyle(.orange)
            Spacer()
        case .next(let sailing):
            nextSailing(sailing)
        case .list(let rows):
            list(rows)
        }
    }

    private func messages(_ disruptions: [Disruption]) -> some View {
        panel {
            ForEach(disruptions, id: \.id) { disruption in
                VStack(alignment: .leading, spacing: 2) {
                    Text(disruption.summary)
                        .fontWeight(.semibold)
                        .foregroundStyle(.yellow)
                    if let details = disruption.details {
                        Text(details)
                    }
                }
            }
        }
    }

    /// Text in place of the departures. Clicking anywhere in it goes back to them.
    private func panel(@ViewBuilder content: () -> some View) -> some View {
        Button(intent: ShowPanelIntent(family: family, panel: nil)) {
            VStack(alignment: .leading, spacing: 6) {
                content()
                Spacer(minLength: 0)
            }
            .font(family == .systemSmall ? .caption2 : .callout)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("B11")
                .font(.caption.bold())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
            Image(systemName: "ferry.fill")
                .font(.caption)
            Text("Lysaker → Nesoddtangen")
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if entry.headerProblem != nil {
                Spacer(minLength: 0)
                Button(intent: ShowPanelIntent(family: family, panel: entry.panel == .problem ? nil : .problem)) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show error")
            }
        }
    }

    private func disruptionBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text)
                .lineLimit(family == .systemSmall ? 2 : 1)
            Image(systemName: "chevron.right")
        }
        .contentShape(Rectangle())
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.yellow)
    }

    private func nextSailing(_ sailing: NextSailing) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: 0)
            Text(sailing.countdown)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(sailing.status)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
            Spacer(minLength: 0)
            switch sailing.note {
            case .cancelled(let text):
                Text(text)
                    .font(.caption2.bold())
                    .foregroundStyle(.orange)
            case .later(let text):
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            case nil:
                EmptyView()
            }
        }
    }

    private func list(_ rows: [SailingRow]) -> some View {
        VStack(spacing: 4) {
            ForEach(rows) { row in
                HStack {
                    Text(row.time)
                        .font(.body.monospacedDigit().bold())
                    if let delay = row.delay {
                        Text(delay)
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                    }
                    if row.live {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Text(row.status)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(row.cancelled ? .red : .white.opacity(0.75))
                }
                .strikethrough(row.cancelled)
            }
            Spacer(minLength: 0)
        }
    }
}

struct DeparturesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "B11Departures", provider: DeparturesProvider()) { entry in
            DeparturesWidgetView(entry: entry)
        }
        .configurationDisplayName("B11 from Lysaker brygge")
        .description("Next boat departures to Nesoddtangen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct B11WidgetBundle: WidgetBundle {
    var body: some Widget {
        DeparturesWidget()
    }
}

import AppIntents
import Foundation
import WidgetKit

/// Text that can temporarily take the place of the departures.
enum Panel: String {
    case messages, problem
}

/// Switches one widget size between departures and a panel.
struct ShowPanelIntent: AppIntent {
    static let title: LocalizedStringResource = "Show B11 details"
    static let isDiscoverable = false

    @Parameter(title: "Widget size") var family: Int
    /// A `Panel`, or nil to go back to the departures.
    @Parameter(title: "Panel") var panel: String?

    init() {}

    init(family: WidgetFamily, panel: Panel?) {
        self.family = family.rawValue
        self.panel = panel?.rawValue
    }

    func perform() async throws -> some IntentResult {
        WidgetState.show(panel.flatMap(Panel.init), family: family)
        return .result()
    }
}

enum WidgetState {
    /// Panels close by themselves so the widget doesn't stay stuck without departures.
    private static let panelDuration: TimeInterval = 2 * 60
    private static let defaults = UserDefaults.standard

    static func show(_ panel: Panel?, family: Int) {
        let now = Date()
        defaults.set(panel?.rawValue, forKey: "panel.\(family)")
        defaults.set(panel == nil ? nil : now.addingTimeInterval(panelDuration), forKey: "panelUntil.\(family)")
        defaults.set(now, forKey: "lastToggle")
    }

    static func panel(family: WidgetFamily) -> (panel: Panel, until: Date)? {
        guard let panel = defaults.string(forKey: "panel.\(family.rawValue)").flatMap(Panel.init),
              let until = defaults.object(forKey: "panelUntil.\(family.rawValue)") as? Date else { return nil }
        return (panel, until)
    }

    /// Whether this refresh comes from a click, which shouldn't wait for the network.
    static var justClicked: Bool {
        guard let toggled = defaults.object(forKey: "lastToggle") as? Date else { return false }
        return abs(toggled.timeIntervalSinceNow) < 5
    }
}

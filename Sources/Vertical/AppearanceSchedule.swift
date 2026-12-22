import Foundation

public enum AppearanceMode: String, CaseIterable, Equatable {
    case system
    case light
    case softWhite
    case dark
    case pureBlack
    case scheduled

    static let preference = "colorScheme"
    static let globalPreference = "globalColorScheme"

    public var isPureSurface: Bool {
        self == .softWhite || self == .pureBlack
    }

    public var resolvedIsDark: Bool? {
        switch self {
        case .light, .softWhite: return false
        case .dark, .pureBlack: return true
        case .system, .scheduled: return nil
        }
    }
}

struct AppearanceSchedule: Equatable {
    static let lightKey = "scheduledLightMinute"
    static let darkKey = "scheduledDarkMinute"
    static let standard = Self(light: 7 * 60, dark: 19 * 60)!

    let light: Int
    let dark: Int

    init?(light: Int, dark: Int) {
        guard (0..<1440).contains(light), (0..<1440).contains(dark), light != dark else { return nil }
        self.light = light
        self.dark = dark
    }

    static func read(_ preferences: [String: String]) -> Self {
        Self(light: preferences[lightKey].flatMap(Int.init) ?? standard.light,
             dark: preferences[darkKey].flatMap(Int.init) ?? standard.dark) ?? standard
    }

    func resolve(at date: Date, calendar: Calendar = .autoupdatingCurrent) -> (dark: Bool, next: Date?) {
        let start = calendar.startOfDay(for: date)
        let anchor = calendar.date(byAdding: .day, value: -1, to: start) ?? start
        var transitions: [(date: Date, dark: Bool, minute: Int)] = []
        for (minute, dark) in [(light, false), (dark, true)] {
            var cursor = anchor.addingTimeInterval(-1)
            let time = DateComponents(hour: minute / 60, minute: minute % 60)
            // One transition per wall-clock boundary. In a gap use the first valid
            // instant after it; in a repeated hour use the first occurrence.
            for _ in 0..<3 {
                guard let next = calendar.nextDate(after: cursor, matching: time,
                    matchingPolicy: .nextTime, repeatedTimePolicy: .first) else { break }
                transitions.append((next, dark, minute))
                guard let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: next)) else { break }
                cursor = day.addingTimeInterval(-1)
            }
        }
        transitions.sort { $0.date == $1.date ? $0.minute < $1.minute : $0.date < $1.date }
        return (transitions.last(where: { $0.date <= date })?.dark ?? false,
                transitions.first(where: { $0.date > date })?.date)
    }
}

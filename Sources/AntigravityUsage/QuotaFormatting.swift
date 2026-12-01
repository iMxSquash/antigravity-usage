import Foundation
import QuotaKit

/// How urgent a bucket is. Drives the bar fill, the menu bar tint and the wording together so they never disagree.
enum QuotaLevel {
    /// At or below this remaining percent, a limit is shown as running low.
    static let lowThresholdPercent = 20

    case normal
    case low
    case exhausted

    init(remainingPercent: Int) {
        if remainingPercent == 0 {
            self = .exhausted
        } else if remainingPercent <= Self.lowThresholdPercent {
            self = .low
        } else {
            self = .normal
        }
    }
}

extension QuotaGroup {
    /// Label for the group switch: "Gemini Models" reads as "Gemini", "Claude and GPT models" as "Claude & GPT".
    var shortName: String {
        let withoutSuffix = name.replacingOccurrences(of: " models", with: "", options: [.caseInsensitive, .anchored, .backwards])
        return withoutSuffix.replacingOccurrences(of: " and ", with: " & ")
    }
}

extension QuotaBucket {
    /// Spoken form for VoiceOver, e.g. "weekly limit".
    var spokenWindow: String {
        switch window {
        case .weekly: String(localized: "weekly limit", comment: "VoiceOver")
        case .fiveHour: String(localized: "5-hour limit", comment: "VoiceOver")
        case .other: String(localized: "\(name) limit", comment: "VoiceOver; quota window named by the CLI")
        }
    }

    /// Title in the panel: the 5-hour window is the session limit.
    var panelTitle: String {
        switch window {
        case .fiveHour: String(localized: "Session (5 h)")
        case .weekly: String(localized: "Weekly", comment: "Weekly quota limit")
        case .other: name
        }
    }

    /// Session first, then weekly, then any window the CLI may add later.
    var displayOrder: Int {
        switch window {
        case .fiveHour: 0
        case .weekly: 1
        case .other: 2
        }
    }

    var level: QuotaLevel? {
        remainingPercent.map(QuotaLevel.init(remainingPercent:))
    }
}

/// The locale of the language the interface is actually shown in, keeping the user's region for the clock
/// style. Formatting with `Locale.current` alone would print French weekdays in an English interface when
/// macOS runs in a language the app does not ship.
enum AppLocale {
    static let current: Locale = {
        let language = AppLanguage.current
        guard Locale.current.language.languageCode?.identifier != language else { return .current }
        // Only the language changes: region and preferences such as the 12/24-hour clock are kept.
        var components = Locale.Components(locale: .current)
        components.languageComponents.languageCode = Locale.LanguageCode(language)
        return Locale(components: components)
    }()
}

/// Formats reset times: a weekday and time when far away, a countdown under a day.
enum ResetFormatting {
    private static let secondsPerMinute = 60
    private static let secondsPerHour = 3_600
    private static let secondsPerDay = 86_400

    /// "resets Thu 11:45", "resets in 3 h 5 min" or "resetting now" once the time has passed but data is not yet refreshed.
    static func caption(for date: Date, now: Date) -> String {
        describe(date, now: now, weekday: .abbreviated) { hours, minutes in
            hours > 0
                ? String(localized: "\(hours) h \(minutes) min", comment: "Countdown in hours and minutes")
                : String(localized: "\(minutes) min", comment: "Countdown in minutes")
        }
    }

    /// Same as `caption` with full words, so VoiceOver reads "Thursday" and "3 hours, 5 minutes" instead of abbreviations.
    static func spoken(for date: Date, now: Date) -> String {
        describe(date, now: now, weekday: .wide) { hours, minutes in
            let seconds = hours * secondsPerHour + minutes * secondsPerMinute
            return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(AppLocale.current))
        }
    }

    private static func describe(
        _ date: Date,
        now: Date,
        weekday: Date.FormatStyle.Symbol.Weekday,
        countdown: (_ hours: Int, _ minutes: Int) -> String
    ) -> String {
        let total = Int(date.timeIntervalSince(now))
        guard total > 0 else { return String(localized: "resetting now", comment: "Quota caption, lowercase") }
        guard total < secondsPerDay else {
            // Day and time as separate arguments, so French can put "à" between them.
            let day = date.formatted(.dateTime.weekday(weekday).locale(AppLocale.current))
            let time = date.formatted(.dateTime.hour().minute().locale(AppLocale.current))
            return String(localized: "resets \(day) \(time)", comment: "Quota caption, lowercase; a weekday, then a time")
        }
        let hours = total / secondsPerHour
        // Never show "0 min" while the reset is still ahead.
        let minutes = max((total % secondsPerHour) / secondsPerMinute, hours > 0 ? 0 : 1)
        return String(localized: "resets in \(countdown(hours, minutes))", comment: "Quota caption, lowercase; a countdown")
    }
}

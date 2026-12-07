import Foundation

/// A `DateFormatter` built once and reused, rebuilt only when what it was
/// built for changes: the calendar it was given, or the user's locale (its
/// identifier, or any `currentLocaleDidChangeNotification` — region settings
/// such as the 12/24-hour clock can change without the identifier changing).
///
/// Creating a `DateFormatter` is expensive, and the callers run on every
/// render. Main-thread use only, like the views and models that own one.
final class CachedDateFormatter {
    private let configure: (DateFormatter) -> Void
    private var cached: DateFormatter?
    private var builtFor: (calendar: Calendar?, locale: String, timeZone: String, generation: Int)?

    /// `configure` sets the format; `calendar`/`locale`/`timeZone` are set beforehand.
    init(_ configure: @escaping (DateFormatter) -> Void) {
        self.configure = configure
        LocaleChangeCounter.startIfNeeded()
    }

    /// The formatter for `calendar` (nil leaves the formatter's default — the
    /// locale's calendar) and the current locale & time zone.
    func formatter(calendar: Calendar? = nil) -> DateFormatter {
        let locale = Locale.current
        let timeZone = calendar?.timeZone ?? .current
        let generation = LocaleChangeCounter.generation
        if let cached, let builtFor, builtFor.calendar == calendar,
           builtFor.locale == locale.identifier,
           builtFor.timeZone == timeZone.identifier,
           builtFor.generation == generation {
            return cached
        }
        let formatter = DateFormatter()
        if let calendar { formatter.calendar = calendar }
        formatter.locale = locale
        formatter.timeZone = timeZone
        configure(formatter)
        cached = formatter
        builtFor = (calendar, locale.identifier, timeZone.identifier, generation)
        return formatter
    }
}

/// Counts `NSLocale.currentLocaleDidChangeNotification` and
/// `.NSSystemTimeZoneDidChange` so cached formatters stay current across region
/// and time-zone changes.
private enum LocaleChangeCounter {
    nonisolated(unsafe) static var generation = 0
    nonisolated(unsafe) private static var observers: [NSObjectProtocol] = []

    static func startIfNeeded() {
        guard observers.isEmpty else { return }
        let names: [Notification.Name] = [
            NSLocale.currentLocaleDidChangeNotification,
            .NSSystemTimeZoneDidChange
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                generation &+= 1
            }
        }
    }
}

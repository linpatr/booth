import Foundation

/// A burst: one press of the shutter takes several photos in a row, and each is kept as its own shot.
///
/// A strip also takes several shots on one press, but it puts them on one sheet with a pause before each.
/// A burst is for picking the best of a moment afterwards, so its photos come quickly and stay apart.
enum Burst {
    /// How many photos one press takes. 1 is a single photo, which is burst off.
    static let choices = [1, 3, 5, 10]

    /// The time from one photo to the next. Three a second is quick enough to catch a face changing and
    /// slow enough for each photo to be a different moment.
    static let interval: Duration = .milliseconds(300)

    /// The count to use for a stored value. Anything that is not one of the choices is a single photo.
    static func count(fromStored value: Int?) -> Int {
        guard let value, choices.contains(value) else { return 1 }
        return value
    }

    static func isOn(_ count: Int) -> Bool { count > 1 }

    /// The count as a menu shows it: "Off", "5 Photos".
    static func title(_ count: Int) -> String {
        isOn(count) ? "\(count) Photos" : "Off"
    }

    /// The time from the first photo of a burst to its last.
    static func length(of count: Int) -> Duration {
        interval * max(0, count - 1)
    }
}

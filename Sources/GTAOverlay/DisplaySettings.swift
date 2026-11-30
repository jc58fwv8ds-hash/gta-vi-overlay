import Foundation

/// User display settings (supervisor note 1035 B7): text size of the
/// subtitles and of the reading displays, how long a subtitle stays at
/// least, and how long a reading page stays before the next one. Read
/// from UserDefaults on every use (cheap, and thread-safe), so a change in
/// the control window applies to the next drawing.
enum DisplaySettings {
    static let subtitleScaleKey = "subtitleFontScale"
    static let readingScaleKey = "readingFontScale"
    static let subtitleHoldKey = "subtitleHoldFactor"
    static let pageSecondsKey = "readingPageSeconds"

    static let scaleChoices: [(String, Double)] = [("小", 0.85), ("標準", 1.0), ("大", 1.2), ("特大", 1.45)]
    static let holdChoices: [(String, Double)] = [("短め", 0.7), ("標準", 1.0), ("長め", 1.4), ("とても長め", 1.9)]
    static let pageChoices: [(String, Double)] = [("6秒", 6), ("8秒", 8), ("12秒", 12), ("20秒", 20)]

    private static func value(_ key: String, _ fallback: Double, _ defaults: UserDefaults = .standard) -> Double {
        let v = defaults.double(forKey: key)
        return v > 0 ? v : fallback
    }

    static var subtitleScale: Double { value(subtitleScaleKey, 1.0) }
    static var readingScale: Double { value(readingScaleKey, 1.0) }
    static var subtitleHoldFactor: Double { value(subtitleHoldKey, 1.0) }
    static var readingPageSeconds: Double { value(pageSecondsKey, 8) }

    /// How long a subtitle stays at least after it was shown (note 1035
    /// B6): 1.2 s plus about 14 Japanese characters a second, times the
    /// user's factor; never under 2.5 s (addendum 7), at most 8 s.
    static func minimumHold(for translation: String, factor: Double = subtitleHoldFactor) -> TimeInterval {
        let chars = translation.filter { !$0.isWhitespace }.count
        // At least 2.5 s (addendum 7: the reference's rule; 0.7 s before).
        return min(8, max(2.5, (1.2 + Double(chars) * 0.07) * factor))
    }
}

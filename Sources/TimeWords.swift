import Foundation

/// The time written out for the widget's ring: "eleven forty-nine", "twelve o'clock".
enum TimeWords {
    /// What the widget's ring says.
    private static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven",
                               "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
                               "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["", "", "twenty", "thirty", "forty", "fifty"]

    static func words(hour: Int, minute: Int, use24Hour: Bool) -> String {
        "\(hourWords(hour, use24Hour: use24Hour)) \(minuteWords(minute))"
    }

    static func hourWords(_ hour: Int, use24Hour: Bool) -> String {
        let hour = ((hour % 24) + 24) % 24
        if !use24Hour {
            let twelve = hour % 12 == 0 ? 12 : hour % 12
            return ones[twelve]
        }
        if hour < 20 { return ones[hour] }
        let tensPart = tens[hour / 10]
        let unit = hour % 10
        return unit == 0 ? tensPart : "\(tensPart)-\(ones[unit])"
    }

    static func minuteWords(_ minute: Int) -> String {
        let minute = ((minute % 60) + 60) % 60
        if minute == 0 { return "o'clock" }
        if minute < 10 { return "oh-\(ones[minute])" }
        if minute < 20 { return ones[minute] }
        let tensPart = tens[minute / 10]
        let unit = minute % 10
        return unit == 0 ? tensPart : "\(tensPart)-\(ones[unit])"
    }
}

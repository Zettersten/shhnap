import Foundation

/// A .NET `TimeSpan` as the Core writes it in JSON: `[-][d.]hh:mm:ss[.fffffff]`, stored as exact 100 ns ticks.
struct VideoTime: Codable, Hashable, Comparable, Sendable {
    static let ticksPerSecond: Int64 = 10_000_000
    static let zero = VideoTime(ticks: 0)

    var ticks: Int64

    init(ticks: Int64) {
        self.ticks = ticks
    }

    init(seconds: Double) {
        ticks = Int64((seconds * Double(Self.ticksPerSecond)).rounded())
    }

    var seconds: Double {
        Double(ticks) / Double(Self.ticksPerSecond)
    }

    static func < (lhs: VideoTime, rhs: VideoTime) -> Bool {
        lhs.ticks < rhs.ticks
    }

    static func + (lhs: VideoTime, rhs: VideoTime) -> VideoTime {
        VideoTime(ticks: lhs.ticks + rhs.ticks)
    }

    static func - (lhs: VideoTime, rhs: VideoTime) -> VideoTime {
        VideoTime(ticks: lhs.ticks - rhs.ticks)
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let value = VideoTime.parse(text) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Unrecognized time span: \(text)"))
        }
        self = value
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(formatted)
    }

    /// The .NET constant format Core reads: no fraction when whole seconds, otherwise up to seven digits.
    var formatted: String {
        let magnitude = ticks.magnitude
        let fraction = magnitude % UInt64(Self.ticksPerSecond)
        let totalSeconds = magnitude / UInt64(Self.ticksPerSecond)
        let seconds = totalSeconds % 60
        let minutes = (totalSeconds / 60) % 60
        let hours = (totalSeconds / 3600) % 24
        let days = totalSeconds / 86_400
        var text = ticks < 0 ? "-" : ""
        if days > 0 { text += "\(days)." }
        text += "\(Self.twoDigits(hours)):\(Self.twoDigits(minutes)):\(Self.twoDigits(seconds))"
        if fraction > 0 {
            let digits = String(fraction)
            text += "." + String(repeating: "0", count: 7 - digits.count) + digits
        }
        return text
    }

    static func parse(_ text: String) -> VideoTime? {
        var rest = Substring(text)
        var negative = false
        if rest.first == "-" {
            negative = true
            rest = rest.dropFirst()
        }
        guard let colon = rest.firstIndex(of: ":") else { return nil }

        var days: Int64 = 0
        var hoursText = rest[..<colon]
        if let dot = hoursText.firstIndex(of: ".") {
            guard let parsedDays = Int64(hoursText[..<dot]), parsedDays >= 0 else { return nil }
            days = parsedDays
            hoursText = hoursText[hoursText.index(after: dot)...]
        }
        let remainder = rest[rest.index(after: colon)...].split(separator: ":", omittingEmptySubsequences: false)
        guard remainder.count == 2,
              let hours = Int64(hoursText), (0..<24).contains(hours),
              let minutes = Int64(remainder[0]), (0..<60).contains(minutes) else { return nil }

        let secondsParts = remainder[1].split(separator: ".", omittingEmptySubsequences: false)
        guard let seconds = Int64(secondsParts[0]), (0..<60).contains(seconds),
              secondsParts.count <= 2 else { return nil }
        var fraction: Int64 = 0
        if secondsParts.count == 2 {
            let digits = secondsParts[1]
            guard (1...7).contains(digits.count), digits.allSatisfy(\.isASCIIDigit),
                  let parsed = Int64(digits) else { return nil }
            fraction = parsed * Int64(pow(10.0, Double(7 - digits.count)))
        }

        let wholeSeconds = ((days * 24 + hours) * 60 + minutes) * 60 + seconds
        let ticks = wholeSeconds * ticksPerSecond + fraction
        return VideoTime(ticks: negative ? -ticks : ticks)
    }

    private static func twoDigits(_ value: UInt64) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        ("0"..."9").contains(self)
    }
}

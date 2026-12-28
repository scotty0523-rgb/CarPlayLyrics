import Foundation

/// Represents a single time-synced lyric line parsed from LRC format.
public struct LyricLine: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    /// Timestamp in seconds from the start of the track.
    public let timestamp: TimeInterval
    /// Lyric text for this line.
    public let text: String

    public init(id: UUID = UUID(), timestamp: TimeInterval, text: String) {
        self.id = id
        self.timestamp = timestamp
        self.text = text
    }
}

/// Parses standard, multi-timestamp, and `[offset:±ms]` LRC strings into sorted `LyricLine` arrays.
public enum LRCParser {
    // Matches [mm:ss.xx], [mm:ss.xxx], or [mm:ss]
    private static let timestampRegex = try! NSRegularExpression(
        pattern: #"\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]"#,
        options: []
    )

    // Matches [offset:+500] or [offset:-300] (milliseconds)
    private static let offsetRegex = try! NSRegularExpression(
        pattern: #"\[offset:\s*([+-]?\d+)\]"#,
        options: [.caseInsensitive]
    )

    public static func parse(_ lrcString: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        var globalOffsetSeconds: TimeInterval = 0
        let rawLines = lrcString.components(separatedBy: .newlines)

        // First pass: check for [offset:±ms] metadata tag
        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let range = NSRange(trimmed.startIndex..., in: trimmed)
            if let match = offsetRegex.firstMatch(in: trimmed, options: [], range: range),
               let valRange = Range(match.range(at: 1), in: trimmed),
               let ms = Double(trimmed[valRange]) {
                // Positive offset in LRC means lyrics appear earlier (subtract from timestamp)
                globalOffsetSeconds = -(ms / 1000.0)
                break
            }
        }

        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let nsLine = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)
            let matches = timestampRegex.matches(in: trimmed, options: [], range: fullRange)
            guard !matches.isEmpty else { continue }

            guard let lastMatch = matches.last else { continue }
            let textStart = lastMatch.range.location + lastMatch.range.length
            let text = nsLine.substring(from: textStart).trimmingCharacters(in: .whitespaces)

            for match in matches {
                guard
                    let minRange = Range(match.range(at: 1), in: trimmed),
                    let secRange = Range(match.range(at: 2), in: trimmed),
                    let minutes = Double(trimmed[minRange]),
                    let seconds = Double(trimmed[secRange])
                else { continue }

                var fractionalSeconds: Double = 0
                if match.range(at: 3).location != NSNotFound,
                   let fracRange = Range(match.range(at: 3), in: trimmed) {
                    let fracStr = String(trimmed[fracRange])
                    if let fracVal = Double(fracStr) {
                        switch fracStr.count {
                        case 1: fractionalSeconds = fracVal / 10.0
                        case 2: fractionalSeconds = fracVal / 100.0
                        default: fractionalSeconds = fracVal / 1000.0
                        }
                    }
                }

                let adjustedTime = max(0, minutes * 60.0 + seconds + fractionalSeconds + globalOffsetSeconds)
                lines.append(LyricLine(timestamp: adjustedTime, text: text.isEmpty ? "♪" : text))
            }
        }

        let sorted = lines.sorted { $0.timestamp < $1.timestamp }

        // Deduplicate consecutive identical instrumental placeholders ("♪")
        var cleaned: [LyricLine] = []
        for line in sorted {
            if line.text == "♪", cleaned.last?.text == "♪" {
                continue
            }
            cleaned.append(line)
        }
        return cleaned
    }

    /// Finds the index of the currently active lyric line for a given playback time.
    public static func activeLineIndex(in lines: [LyricLine], at currentTime: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var result: Int? = nil

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].timestamp <= currentTime + 0.15 {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }
}

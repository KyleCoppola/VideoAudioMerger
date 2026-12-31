import Foundation

public struct MediaProbe: Equatable, Sendable {
    public var duration: Double
    public var frameRate: Double
    public var hasVideo: Bool
    public var hasAudio: Bool

    public init(duration: Double, frameRate: Double, hasVideo: Bool, hasAudio: Bool) {
        self.duration = duration
        self.frameRate = frameRate
        self.hasVideo = hasVideo
        self.hasAudio = hasAudio
    }
}

public enum FFmpegProbe {
    public static func parse(_ stderr: String) -> MediaProbe {
        MediaProbe(
            duration: duration(from: stderr) ?? 0,
            frameRate: frameRate(from: stderr) ?? 30,
            hasVideo: firstMatch(in: stderr, pattern: #"(?m)^\s*Stream #\d+:\d+[^\r\n]*: Video:"#) != nil,
            hasAudio: firstMatch(in: stderr, pattern: #"(?m)^\s*Stream #\d+:\d+[^\r\n]*: Audio:"#) != nil
        )
    }

    public static func duration(from stderr: String) -> Double? {
        guard let match = firstMatch(in: stderr, pattern: #"Duration: (\d+):(\d+):(\d+(?:\.\d+)?)"#) else {
            return nil
        }
        guard
            let hours = Double(match[1]),
            let minutes = Double(match[2]),
            let seconds = Double(match[3])
        else {
            return nil
        }
        let result = hours * 3600 + minutes * 60 + seconds
        return result.isFinite ? result : nil
    }

    public static func frameRate(from stderr: String) -> Double? {
        if let match = firstMatch(in: stderr, pattern: #"(\d+(?:\.\d+)?) fps"#), let value = Double(match[1]), value.isFinite, value > 0 {
            return value
        }
        if let match = firstMatch(in: stderr, pattern: #"(\d+(?:\.\d+)?) tbr"#), let value = Double(match[1]), value.isFinite, value > 0 {
            return value
        }
        return nil
    }

    private static func firstMatch(in text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        return (0 ..< match.numberOfRanges).compactMap { index in
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
    }
}

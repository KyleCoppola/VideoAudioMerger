import Foundation

public struct SyncLayout: Equatable, Sendable {
    public var audioDelay: Double
    public var videoDuration: Double
    public var audioDuration: Double

    public init(audioDelay: Double, videoDuration: Double, audioDuration: Double) {
        self.audioDelay = audioDelay
        self.videoDuration = max(0, videoDuration)
        self.audioDuration = max(0, audioDuration)
    }

    public var displayStart: Double { min(0, audioDelay) }

    public var displayEnd: Double {
        max(videoDuration, audioDelay + audioDuration)
    }

    public var displayDuration: Double {
        max(0.001, displayEnd - displayStart)
    }

    public var compositionVideoStart: Double { audioDelay < 0 ? -audioDelay : 0 }

    public var compositionAudioStart: Double { audioDelay > 0 ? audioDelay : 0 }

    public var compositionDuration: Double {
        max(compositionVideoStart + videoDuration, compositionAudioStart + audioDuration)
    }

    public var overlap: ClosedRange<Double>? {
        let start = max(0, audioDelay)
        let end = min(videoDuration, audioDelay + audioDuration)
        guard end > start else { return nil }
        return start ... end
    }

    public var overlapDuration: Double {
        guard let overlap else { return 0 }
        return overlap.upperBound - overlap.lowerBound
    }

    public func x(forTime time: Double, width: Double) -> Double {
        guard width > 0 else { return 0 }
        return (time - displayStart) / displayDuration * width
    }

    public func time(forX x: Double, width: Double) -> Double {
        guard width > 0 else { return displayStart }
        return displayStart + (x / width) * displayDuration
    }

    public func compositionTime(forDisplayTime time: Double) -> Double {
        time - displayStart
    }

    public func displayTime(forCompositionTime time: Double) -> Double {
        time + displayStart
    }

    public static func clampDelay(
        _ delay: Double,
        videoDuration: Double,
        audioDuration: Double
    ) -> Double {
        let limit = max(max(videoDuration, audioDuration), 1)
        return min(max(delay, -limit), limit)
    }

    public static func formatSeconds(_ value: Double) -> String {
        if abs(value) < 0.0005 {
            return "0.000 s"
        }
        let sign = value > 0 ? "+" : "-"
        return String(format: "%@%.3f s", sign, abs(value))
    }

    public static func formatOffset(_ value: Double) -> String {
        String(format: "%.4f", value)
    }

    public static var zeroEpsilon: Double { 0.0005 }
}

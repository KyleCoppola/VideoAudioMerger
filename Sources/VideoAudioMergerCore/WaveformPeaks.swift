import Foundation

public enum WaveformPeaks {
    public static func downsample(_ samples: [Float], count: Int) -> [Float] {
        guard count > 0, !samples.isEmpty else { return [] }
        if samples.count <= count {
            return samples.map { abs($0) }
        }

        let bucketSize = Double(samples.count) / Double(count)
        return (0 ..< count).map { index in
            let start = Int((Double(index) * bucketSize).rounded(.down))
            let end = min(samples.count, max(start + 1, Int((Double(index + 1) * bucketSize).rounded(.down))))
            var peak: Float = 0
            var i = start
            while i < end {
                peak = max(peak, abs(samples[i]))
                i += 1
            }
            return peak
        }
    }

    public static func floats(fromLittleEndianPCM data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.size
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { buffer in
            Array(buffer.bindMemory(to: Float.self).prefix(count))
        }
    }

    public static func pcmSampleRate(forDuration duration: Double) -> Int {
        let safeDuration = max(duration, 0.25)
        let rate = 1600.0 / safeDuration
        return Int(min(4000, max(80, rate)).rounded())
    }
}

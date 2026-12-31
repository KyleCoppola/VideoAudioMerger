import AppKit
import SwiftUI
import VideoAudioMergerCore

struct SyncTimelineView: View {
    let layout: SyncLayout
    let peaks: [Float]
    let thumbnails: [NSImage]
    let playheadDisplayTime: Double
    let onDelayChange: (Double) -> Void
    let onDelayCommit: () -> Void
    let onSeek: (Double) -> Void

    @State private var dragOriginDelay: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            VStack(spacing: 6) {
                ruler(width: width)
                    .gesture(seekGesture(width: width))
                videoLane(width: width)
                    .gesture(seekGesture(width: width))
                    .help("Click to seek")
                audioLane(width: width)
            }
            .overlay(alignment: .topLeading) {
                playhead(width: width, height: proxy.size.height)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sync timeline")
        }
    }

    private func ruler(width: Double) -> some View {
        TimelineRuler(layout: layout, width: width)
            .frame(height: 16)
    }

    private func videoLane(width: Double) -> some View {
        ZStack(alignment: .leading) {
            laneBackground
            overlapHighlight(width: width)
            positioned(start: 0, duration: layout.videoDuration, width: width) {
                FilmstripView(images: thumbnails)
            }
        }
        .frame(height: 54)
        .accessibilityLabel("Video track")
    }

    private func audioLane(width: Double) -> some View {
        ZStack(alignment: .leading) {
            laneBackground
            overlapHighlight(width: width)
            positioned(start: layout.audioDelay, duration: layout.audioDuration, width: width) {
                WaveformView(peaks: peaks)
                    .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .gesture(audioDragGesture(width: width))
            .help("Drag the waveform to shift audio")
        }
        .frame(height: 64)
        .accessibilityLabel("Audio track")
        .accessibilityValue(SyncLayout.formatSeconds(layout.audioDelay))
        .accessibilityAdjustableAction { direction in
            let step = 0.05
            switch direction {
            case .increment:
                onDelayChange(layout.audioDelay + step)
                onDelayCommit()
            case .decrement:
                onDelayChange(layout.audioDelay - step)
                onDelayCommit()
            @unknown default:
                break
            }
        }
    }

    private var laneBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.secondary.opacity(0.08))
    }

    @ViewBuilder
    private func overlapHighlight(width: Double) -> some View {
        if let overlap = layout.overlap {
            let x = layout.x(forTime: overlap.lowerBound, width: width)
            let w = layout.x(forTime: overlap.upperBound, width: width) - x
            HStack(spacing: 0) {
                Color.clear.frame(width: max(0, x))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
                    .frame(width: max(1, w))
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
        }
    }

    private func positioned<Content: View>(
        start: Double,
        duration: Double,
        width: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let x = layout.x(forTime: start, width: width)
        let w = max(8, layout.x(forTime: start + duration, width: width) - x)
        return HStack(spacing: 0) {
            Color.clear.frame(width: max(0, x))
            content()
                .frame(width: w)
            Spacer(minLength: 0)
        }
    }

    private func playhead(width: Double, height: Double) -> some View {
        let x = layout.x(forTime: playheadDisplayTime, width: width)
        return Rectangle()
            .fill(Color.accentColor)
            .frame(width: 1.5, height: height)
            .offset(x: x)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func seekGesture(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                onSeek(layout.time(forX: value.location.x, width: width))
            }
    }

    private func audioDragGesture(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragOriginDelay == nil {
                    dragOriginDelay = layout.audioDelay
                }
                guard let dragOriginDelay else { return }
                let delta = value.translation.width / width * layout.displayDuration
                onDelayChange(dragOriginDelay + delta)
            }
            .onEnded { _ in
                dragOriginDelay = nil
                onDelayCommit()
            }
    }
}

struct FilmstripView: View {
    let images: [NSImage]

    var body: some View {
        GeometryReader { proxy in
            if images.isEmpty {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.blue.opacity(0.18))
                    .overlay {
                        Image(systemName: "film")
                            .foregroundStyle(.secondary)
                    }
            } else {
                HStack(spacing: 1) {
                    ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }
}

struct WaveformView: View {
    let peaks: [Float]

    var body: some View {
        Canvas { context, size in
            let samples = peaks
            let maximum = max(0.01, CGFloat(samples.max() ?? 1))
            let mid = size.height / 2
            let step = size.width / CGFloat(max(samples.count, 1))
            let bar = max(1, step * 0.72)
            for (index, peak) in samples.enumerated() {
                let height = max(1, CGFloat(peak) / maximum * (size.height * 0.46))
                let x = CGFloat(index) * step
                let rect = CGRect(x: x, y: mid - height, width: bar, height: height * 2)
                context.fill(Path(roundedRect: rect, cornerRadius: 0.5), with: .color(.purple.opacity(0.9)))
            }
        }
        .overlay {
            if peaks.isEmpty { Text("Waveform unavailable").foregroundStyle(.secondary) }
        }
        .accessibilityHidden(true)
    }
}

struct TimelineRuler: View {
    let layout: SyncLayout
    let width: Double

    var body: some View {
        Canvas { context, size in
            let interval = tickInterval(for: layout.displayDuration)
            var time = (layout.displayStart / interval).rounded(.up) * interval
            while time < layout.displayEnd - interval * 0.4 {
                let x = layout.x(forTime: time, width: size.width)
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height - 4))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
                let label = tickLabel(time)
                context.draw(
                    Text(label).font(.system(size: 10)).foregroundColor(.secondary),
                    at: CGPoint(x: x + 2, y: 6),
                    anchor: .leading
                )
                time += interval
            }
        }
        .accessibilityHidden(true)
    }

    private func tickInterval(for duration: Double) -> Double {
        if duration <= 2 { return 0.2 }
        if duration <= 8 { return 1 }
        if duration <= 40 { return 5 }
        if duration <= 120 { return 10 }
        return max(30, (duration / 8 / 30).rounded(.up) * 30)
    }

    private func tickLabel(_ time: Double) -> String {
        if abs(time) < 0.001 { return "0" }
        if layout.displayDuration < 8 {
            return String(format: "%.1f", time)
        }
        return String(format: "%.0f", time)
    }
}

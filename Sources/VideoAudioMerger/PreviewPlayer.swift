import AVFoundation
import AppKit
import CoreMedia
import VideoAudioMergerCore

enum PreviewPlayerError: Error, LocalizedError {
    case noVideoTrack
    case noAudioTrack

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "The video file has no playable video track."
        case .noAudioTrack:
            return "The audio file has no playable audio track."
        }
    }
}

@MainActor
final class PreviewPlayer {
    let avPlayer = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    var onTime: ((Double) -> Void)?
    var onEnded: (() -> Void)?
    var onError: ((String) -> Void)?

    init() {
        avPlayer.automaticallyWaitsToMinimizeStalling = true
    }

    func teardown() {
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        removeObservers()
    }

    func play() {
        avPlayer.play()
    }

    func pause() {
        avPlayer.pause()
    }

    var isPlaying: Bool {
        avPlayer.timeControlStatus == .playing
    }

    func seek(toCompositionTime seconds: Double) {
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        avPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func rebuild(video: URL, audio: URL, layout: SyncLayout, resumeDisplayTime: Double?) async {
        removeObservers()
        do {
            let composition = try await makeComposition(video: video, audio: audio, layout: layout)
            try Task.checkCancellation()
            let item = AVPlayerItem(asset: composition)
            avPlayer.replaceCurrentItem(with: item)
            installObservers(for: item)
            await waitUntilReady(item)
            try Task.checkCancellation()
            if item.status == .failed {
                let message = item.error?.localizedDescription ?? "Preview playback failed."
                onError?(message)
                return
            }
            let resume = resumeDisplayTime.map { layout.compositionTime(forDisplayTime: $0) } ?? 0
            seek(toCompositionTime: resume)
        } catch {
            guard !Task.isCancelled else { return }
            avPlayer.replaceCurrentItem(with: nil)
            onError?(error.localizedDescription)
        }
    }

    private func makeComposition(video: URL, audio: URL, layout: SyncLayout) async throws -> AVMutableComposition {
        let composition = AVMutableComposition()
        let options = [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        let videoAsset = AVURLAsset(url: video, options: options)
        let audioAsset = AVURLAsset(url: audio, options: options)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let videoDuration = try await videoAsset.load(.duration)
        let audioDuration = try await audioAsset.load(.duration)

        guard let sourceVideo = videoTracks.first else {
            throw PreviewPlayerError.noVideoTrack
        }
        guard let destinationVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw PreviewPlayerError.noVideoTrack
        }

        let videoRange = CMTimeRange(start: .zero, duration: videoDuration)
        let videoAt = CMTime(seconds: layout.compositionVideoStart, preferredTimescale: 600)
        try destinationVideo.insertTimeRange(videoRange, of: sourceVideo, at: videoAt)
        destinationVideo.preferredTransform = try await sourceVideo.load(.preferredTransform)

        guard let sourceAudio = audioTracks.first,
           let destinationAudio = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) else { throw PreviewPlayerError.noAudioTrack }
        let audioRange = CMTimeRange(start: .zero, duration: audioDuration)
        let audioAt = CMTime(seconds: layout.compositionAudioStart, preferredTimescale: 600)
        try destinationAudio.insertTimeRange(audioRange, of: sourceAudio, at: audioAt)

        return composition
    }

    private func waitUntilReady(_ item: AVPlayerItem) async {
        for _ in 0 ..< 80 {
            if Task.isCancelled || item.status != .unknown {
                return
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    private func installObservers(for item: AVPlayerItem) {
        let interval = CMTime(seconds: 0.03, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                if time.seconds.isFinite { self?.onTime?(time.seconds) }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.onEnded?()
            }
        }
    }

    private func removeObservers() {
        if let timeObserver {
            avPlayer.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }
}

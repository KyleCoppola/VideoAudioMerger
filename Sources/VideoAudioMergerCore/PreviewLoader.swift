import Foundation

public struct PreviewBundle: Equatable, Sendable {
    public var remuxedVideo: URL
    public var remuxedAudio: URL
    public var videoDuration: Double
    public var audioDuration: Double
    public var frameRate: Double
    public var peaks: [Float]
    public var thumbnailPaths: [URL]

    public init(
        remuxedVideo: URL,
        remuxedAudio: URL,
        videoDuration: Double,
        audioDuration: Double,
        frameRate: Double,
        peaks: [Float],
        thumbnailPaths: [URL]
    ) {
        self.remuxedVideo = remuxedVideo
        self.remuxedAudio = remuxedAudio
        self.videoDuration = videoDuration
        self.audioDuration = audioDuration
        self.frameRate = frameRate
        self.peaks = peaks
        self.thumbnailPaths = thumbnailPaths
    }
}

public struct PreviewLoader: Sendable {
    public var ffmpeg: URL

    public init(ffmpeg: URL) {
        self.ffmpeg = ffmpeg
    }

    public func load(video: URL, audio: URL, workDirectory: URL) throws -> PreviewBundle {
        try Task.checkCancellation()
        guard MediaFile.isReadableMedia(video), MediaFile.isReadableMedia(audio) else {
            throw MergeError.ffmpegFailed("Choose two readable media files.")
        }
        try FileManager.default.createDirectory(
            at: workDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: workDirectory) } }


        let remuxedVideo = workDirectory.appendingPathComponent("preview-video.mp4")
        let remuxedAudio = workDirectory.appendingPathComponent("preview-audio.mp4")
        try makePreviewVideo(input: video, output: remuxedVideo)
        try makePreviewAudio(input: audio, output: remuxedAudio)

        let videoProbe = try probe(remuxedVideo)
        let audioProbe = try probe(remuxedAudio)
        let videoDuration = max(videoProbe.duration, 0.001)
        let audioDuration = max(audioProbe.duration, 0.001)
        let frameRate = videoProbe.frameRate > 0 ? videoProbe.frameRate : 30

        let peaks = (try? waveform(from: remuxedAudio, duration: audioDuration, workDirectory: workDirectory)) ?? []
        let thumbs = (try? thumbnails(from: remuxedVideo, duration: videoDuration, workDirectory: workDirectory)) ?? []

        try Task.checkCancellation()
        complete = true
        return PreviewBundle(
            remuxedVideo: remuxedVideo,
            remuxedAudio: remuxedAudio,
            videoDuration: videoDuration,
            audioDuration: audioDuration,
            frameRate: frameRate,
            peaks: peaks,
            thumbnailPaths: thumbs
        )
    }

    private func makePreviewVideo(input: URL, output: URL) throws {
        var commands: [MergeCommand] = []
        for forceMP4 in [true, false] {
            for encoder in PreviewVideoEncoder.allCases {
                commands.append(
                    MergeCommand.previewVideo(
                        ffmpegPath: ffmpeg.path,
                        input: input,
                        output: output,
                        encoder: encoder,
                        forceMP4: forceMP4
                    )
                )
            }
        }
        try runFirstSuccess(commands)
    }

    private func makePreviewAudio(input: URL, output: URL) throws {
        try runFirstSuccess([
            MergeCommand.previewAudio(ffmpegPath: ffmpeg.path, input: input, output: output, forceMP4: true),
            MergeCommand.previewAudio(ffmpegPath: ffmpeg.path, input: input, output: output, forceMP4: false),
        ])
    }

    private func probe(_ url: URL) throws -> MediaProbe {
        var lastError: MergeError = .ffmpegFailed("Could not read media info.")
        for forceMP4 in [true, false] {
            let result = try Merger.run(
                MergeCommand.probe(ffmpegPath: ffmpeg.path, url: url, forceMP4: forceMP4)
            )
            let parsed = FFmpegProbe.parse(result.stderr)
            if parsed.duration > 0 {
                return parsed
            }
            lastError = .ffmpegFailed(Merger.usefulError(from: result.stderr))
        }
        throw lastError
    }

    private func waveform(from url: URL, duration: Double, workDirectory: URL) throws -> [Float] {
        let pcm = workDirectory.appendingPathComponent("waveform.f32")
        defer { try? FileManager.default.removeItem(at: pcm) }
        let sampleRate = WaveformPeaks.pcmSampleRate(forDuration: duration)
        try runFirstSuccess([
            MergeCommand.pcm(
                ffmpegPath: ffmpeg.path,
                input: url,
                output: pcm,
                sampleRate: sampleRate,
                forceMP4: true
            ),
            MergeCommand.pcm(
                ffmpegPath: ffmpeg.path,
                input: url,
                output: pcm,
                sampleRate: sampleRate,
                forceMP4: false
            ),
        ])
        let data = try Data(contentsOf: pcm)
        return WaveformPeaks.downsample(WaveformPeaks.floats(fromLittleEndianPCM: data), count: 800)
    }

    private func thumbnails(from url: URL, duration: Double, workDirectory: URL) throws -> [URL] {
        let pattern = workDirectory.appendingPathComponent("thumb_%02d.jpg")
        let fps = min(16, 12 / max(duration, 0.25))
        try runFirstSuccess([
            MergeCommand.thumbnails(
                ffmpegPath: ffmpeg.path,
                input: url,
                outputPattern: pattern,
                fps: fps,
                forceMP4: true
            ),
            MergeCommand.thumbnails(
                ffmpegPath: ffmpeg.path,
                input: url,
                outputPattern: pattern,
                fps: fps,
                forceMP4: false
            ),
        ])
        let files = try FileManager.default.contentsOfDirectory(
            at: workDirectory,
            includingPropertiesForKeys: nil
        )
        return files
            .filter { $0.lastPathComponent.hasPrefix("thumb_") && $0.pathExtension.lowercased() == "jpg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func runFirstSuccess(_ commands: [MergeCommand]) throws {
        var lastError: MergeError = .ffmpegFailed("ffmpeg failed.")
        for (index, command) in commands.enumerated() {
            if commands.prefix(index).contains(command) { continue }
            let result = try Merger.run(command)
            if result.status == 0 {
                return
            }
            lastError = .ffmpegFailed(Merger.usefulError(from: result.stderr))
        }
        throw lastError
    }
}

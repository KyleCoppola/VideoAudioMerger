import Foundation

public struct MergeCommand: Equatable, Sendable {
    public var executable: String
    public var arguments: [String]

    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    public static func mux(
        ffmpegPath: String,
        video: URL,
        audio: URL,
        output: URL,
        forceMP4: Bool = true,
        audioDelaySeconds: Double = 0
    ) -> MergeCommand {
        var arguments: [String] = [
            "-hide_banner",
            "-nostdin",
            "-n", "-nostats", "-xerror", "-abort_on", "empty_output_stream",
            "-fflags", "+genpts",
        ]

        let delay = audioDelaySeconds
        if delay > SyncLayout.zeroEpsilon {
            arguments.append(contentsOf: inputArguments(for: video, forceMP4: forceMP4))
            arguments.append(contentsOf: ["-itsoffset", SyncLayout.formatOffset(delay)])
            arguments.append(contentsOf: inputArguments(for: audio, forceMP4: forceMP4))
        } else if delay < -SyncLayout.zeroEpsilon {
            arguments.append(contentsOf: ["-itsoffset", SyncLayout.formatOffset(-delay)])
            arguments.append(contentsOf: inputArguments(for: video, forceMP4: forceMP4))
            arguments.append(contentsOf: inputArguments(for: audio, forceMP4: forceMP4))
        } else {
            arguments.append(contentsOf: inputArguments(for: video, forceMP4: forceMP4))
            arguments.append(contentsOf: inputArguments(for: audio, forceMP4: forceMP4))
        }

        arguments.append(contentsOf: [
            "-map", "0:V:0",
            "-map", "1:a:0",
            "-map_metadata", "-1",
            "-map_metadata:s", "-1",
            "-map_chapters", "-1",
            "-c", "copy",
            "-avoid_negative_ts", "make_zero",
            "-shortest",
            "-movflags", "+faststart",
            output.path,
        ])
        return MergeCommand(executable: ffmpegPath, arguments: arguments)
    }

    public static func inputArguments(for url: URL, forceMP4: Bool) -> [String] {
        var flags = [
            "-protocol_whitelist", "file",
            "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,aac",
        ]
        if forceMP4 && MediaFile.usesMP4Demuxer(url) {
            flags += ["-f", "mp4"]
        }
        return flags + ["-i", url.path]
    }

    public static func probe(ffmpegPath: String, url: URL, forceMP4: Bool) -> MergeCommand {
        var arguments = ["-hide_banner", "-nostdin"]
        arguments.append(contentsOf: inputArguments(for: url, forceMP4: forceMP4))
        return MergeCommand(executable: ffmpegPath, arguments: arguments)
    }

    public static func previewVideo(
        ffmpegPath: String,
        input: URL,
        output: URL,
        encoder: PreviewVideoEncoder,
        forceMP4: Bool
    ) -> MergeCommand {
        var arguments = ["-hide_banner", "-nostdin", "-nostats", "-y"]
        arguments.append(contentsOf: inputArguments(for: input, forceMP4: forceMP4))
        arguments.append(contentsOf: [
            "-map", "0:V:0", "-an",
            "-vf", "scale=640:-2",
            "-pix_fmt", "yuv420p",
            "-c:v", encoder.rawValue,
        ])
        arguments.append(contentsOf: encoder.extraArguments)
        arguments.append(contentsOf: ["-movflags", "+faststart", output.path])
        return MergeCommand(executable: ffmpegPath, arguments: arguments)
    }

    public static func previewAudio(
        ffmpegPath: String,
        input: URL,
        output: URL,
        forceMP4: Bool
    ) -> MergeCommand {
        var arguments = ["-hide_banner", "-nostdin", "-nostats", "-y"]
        arguments.append(contentsOf: inputArguments(for: input, forceMP4: forceMP4))
        arguments.append(contentsOf: [
            "-map", "0:a:0", "-vn",
            "-c:a", "aac",
            "-ac", "2",
            "-b:a", "128k",
            "-movflags", "+faststart",
            output.path,
        ])
        return MergeCommand(executable: ffmpegPath, arguments: arguments)
    }

    public static func pcm(
        ffmpegPath: String,
        input: URL,
        output: URL,
        sampleRate: Int,
        forceMP4: Bool
    ) -> MergeCommand {
        var arguments = ["-hide_banner", "-nostdin", "-nostats", "-y"]
        arguments.append(contentsOf: inputArguments(for: input, forceMP4: forceMP4))
        arguments.append(contentsOf: [
            // Rectify before resampling so audible frequencies survive in a slow amplitude envelope.
            "-af", "aformat=channel_layouts=mono,aeval=abs(val(0))",
            "-ac", "1",
            "-ar", "\(sampleRate)",
            "-f", "f32le",
            output.path,
        ])
        return MergeCommand(executable: ffmpegPath, arguments: arguments)
    }

    public static func thumbnails(
        ffmpegPath: String,
        input: URL,
        outputPattern: URL,
        fps: Double,
        forceMP4: Bool
    ) -> MergeCommand {
        let safeFPS = max(0.000001, fps)
        var arguments = ["-hide_banner", "-nostdin", "-nostats", "-y"]
        arguments.append(contentsOf: inputArguments(for: input, forceMP4: forceMP4))
        arguments.append(contentsOf: [
            "-vf",
            String(format: "fps=%.6f,scale=96:54:force_original_aspect_ratio=decrease,pad=96:54:(ow-iw)/2:(oh-ih)/2", safeFPS),
            "-frames:v", "16",
            outputPattern.path,
        ])
        return MergeCommand(executable: ffmpegPath, arguments: arguments)
    }
}

public enum PreviewVideoEncoder: String, Equatable, Sendable, CaseIterable {
    case videotoolbox = "h264_videotoolbox"
    case x264 = "libx264"
    case mpeg4 = "mpeg4"

    var extraArguments: [String] {
        switch self {
        case .videotoolbox:
            return ["-allow_sw", "1", "-b:v", "2M"]
        case .x264:
            return ["-preset", "ultrafast", "-crf", "28"]
        case .mpeg4:
            return ["-q:v", "5"]
        }
    }
}

public enum MergeError: Error, Equatable, LocalizedError {
    case ffmpegNotFound
    case ffmpegFailed(String)

    public var errorDescription: String? {
        switch self {
        case .ffmpegNotFound:
            return "Choose an installed ffmpeg executable that you trust."
        case .ffmpegFailed(let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "ffmpeg failed to merge the files." : trimmed
        }
    }
}

import Foundation

public enum FileRole: String, Equatable, Sendable {
    case video
    case audio
    case unknown
}

public enum FileRoleGuess {
    private static let audioHints = [
        "audio", "sound", "soundtrack", "aac", "m4a", "opus", "mp3", "atmos",
    ]

    private static let videoHints = [
        "video", "avc", "h264", "h265", "hevc", "vp9", "av1", "videoplayback", "visual",
    ]

    public static func role(for url: URL) -> FileRole {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()

        if ["m4a", "aac", "mp3", "opus", "wav", "flac"].contains(ext) {
            return .audio
        }

        let looksAudio = audioHints.contains { name.contains($0) }
        let looksVideo = videoHints.contains { name.contains($0) }

        if looksAudio && !looksVideo {
            return .audio
        }
        if looksVideo && !looksAudio {
            return .video
        }
        return .unknown
    }
}

public struct InputAssignment: Equatable, Sendable {
    public var video: URL?
    public var audio: URL?

    public init(video: URL? = nil, audio: URL? = nil) {
        self.video = video
        self.audio = audio
    }
}

public enum InputAssigner {
    private static func roleOfFirstIsAudio(_ media: [URL]) -> Bool {
        let first = FileRoleGuess.role(for: media[0])
        let second = FileRoleGuess.role(for: media[1])
        if first == second { return false }
        return first == .audio || second == .video
    }

    /// Assigns dropped files to video/audio slots.
    /// Filename hints win; leftover files fill empty slots in drop order (first = video).
    public static func assign(
        urls: [URL],
        existing: InputAssignment = InputAssignment(),
        preferredSlot: FileRole? = nil
    ) -> InputAssignment {
        let media = urls.filter { MediaFile.isSupported($0) }
        guard !media.isEmpty else { return existing }

        if media.count == 2 {
            let reverse = roleOfFirstIsAudio(media)
            return InputAssignment(video: media[reverse ? 1 : 0], audio: media[reverse ? 0 : 1])
        }
        if let slot = preferredSlot, slot != .unknown {
            var next = existing
            if slot == .audio { next.audio = media[0] } else { next.video = media[0] }
            return next
        }

        var assignment = existing
        var leftover: [URL] = []

        for url in media {
            switch FileRoleGuess.role(for: url) {
            case .video:
                assignment.video = url
            case .audio:
                assignment.audio = url
            case .unknown:
                leftover.append(url)
            }
        }

        for url in leftover {
            if assignment.video == nil {
                assignment.video = url
            } else if assignment.audio == nil {
                assignment.audio = url
            }
        }

        return assignment
    }
}

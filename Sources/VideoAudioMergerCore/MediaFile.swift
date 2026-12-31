import Foundation

public enum MediaFile: Sendable {
    public static let supportedExtensions: Set<String> = [
        "m4s", "mp4", "m4a", "m4v", "aac", "mov", "webm", "mkv",
    ]

    public static func isSupported(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isReadableMedia(_ url: URL) -> Bool {
        guard url.isFileURL, isSupported(url),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        else { return false }
        return info.isRegularFile == true && info.isSymbolicLink == false && (info.fileSize ?? 0) > 0
            && FileManager.default.isReadableFile(atPath: url.path)
    }

    public static func usesMP4Demuxer(_ url: URL) -> Bool {
        ["m4s", "mp4", "m4a", "m4v", "mov"].contains(url.pathExtension.lowercased())
    }

    public static func defaultOutputURL(video: URL) -> URL {
        let stem = video.deletingPathExtension().lastPathComponent
        return video.deletingLastPathComponent().appendingPathComponent("\(stem)_merged.mp4")
    }
}

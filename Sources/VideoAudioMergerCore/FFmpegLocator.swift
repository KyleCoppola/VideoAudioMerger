import Foundation

public enum FFmpegLocator {
    /// Accept only an explicit choice. Homebrew installs symlinks into its bin directory.
    public static func validated(_ url: URL?) -> URL? {
        guard let url, url.isFileURL, url.lastPathComponent == "ffmpeg" else { return nil }
        let executable = url.resolvingSymlinksInPath()
        guard (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isExecutableFile(atPath: executable.path)
        else { return nil }
        return executable
    }
}

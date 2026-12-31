import Darwin
import Foundation

public struct MergeProcessResult: Equatable, Sendable {
    public var status: Int32
    public var stderr: String

    public init(status: Int32, stderr: String) {
        self.status = status
        self.stderr = stderr
    }
}

public struct Merger: Sendable {
    public var execute: @Sendable (MergeCommand) throws -> MergeProcessResult

    public init(execute: @escaping @Sendable (MergeCommand) throws -> MergeProcessResult) {
        self.execute = execute
    }

    public static var live: Merger {
        Merger { try run($0) }
    }

    public func merge(
        video: URL,
        audio: URL,
        output: URL,
        ffmpeg: URL,
        audioDelaySeconds: Double = 0
    ) throws {
        try Task.checkCancellation()
        let files = FileManager.default
        guard MediaFile.isReadableMedia(video), MediaFile.isReadableMedia(audio),
              audioDelaySeconds.isFinite else {
            throw MergeError.ffmpegFailed("Choose readable video and audio files and a valid offset.")
        }
        guard output.isFileURL, output.pathExtension.lowercased() == "mp4",
              !files.fileExists(atPath: output.path) else {
            throw MergeError.ffmpegFailed("Choose a new MP4 filename. Existing files are protected.")
        }

        // A sibling staging directory permits an atomic, exclusive rename on the same volume.
        let directory = output.deletingLastPathComponent()
            .appendingPathComponent(".videoaudiomerger-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        var lastError = MergeError.ffmpegFailed("The selected tracks could not be copied into MP4.")
        for forceMP4 in [true, false] {
            let staged = directory.appendingPathComponent(forceMP4 ? "merge.mp4" : "retry.mp4")
            let command = MergeCommand.mux(
                ffmpegPath: ffmpeg.path, video: video, audio: audio, output: staged,
                forceMP4: forceMP4, audioDelaySeconds: audioDelaySeconds
            )
            let result = try execute(command)
            try Task.checkCancellation()
            guard result.status == 0 else {
                lastError = .ffmpegFailed(Self.usefulError(from: result.stderr))
                continue
            }
            guard MediaFile.isReadableMedia(staged) else {
                throw MergeError.ffmpegFailed("FFmpeg did not produce a readable MP4.")
            }
            let file = try FileHandle(forReadingFrom: staged)
            defer { try? file.close() }
            guard let header = try file.read(upToCount: 12), header.count == 12,
                  header[4..<8].elementsEqual("ftyp".utf8) else {
                throw MergeError.ffmpegFailed("The export has an invalid MP4 header.")
            }
            // With only an input and no destination FFmpeg prints stream info and exits nonzero.
            let info = try execute(.probe(ffmpegPath: ffmpeg.path, url: staged, forceMP4: true))
            let probe = FFmpegProbe.parse(info.stderr)
            guard probe.duration > 0, probe.hasVideo, probe.hasAudio else {
                throw MergeError.ffmpegFailed("The export could not be verified. Check the tracks and offset.")
            }
            try Task.checkCancellation()
            guard renamex_np(staged.path, output.path, UInt32(RENAME_EXCL)) == 0 else {
                throw MergeError.ffmpegFailed("Could not save the MP4. Choose a new name in a writable folder.")
            }
            return
        }
        throw lastError
    }

    /// Drain diagnostics while the child is running. Waiting first can deadlock on a full pipe.
    public static func run(_ command: MergeCommand) throws -> MergeProcessResult {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.environment = ["LC_ALL": "C", "AV_LOG_FORCE_NOCOLOR": "1"]
        let pipe = Pipe()
        process.standardError = pipe
        let exit = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exit.signal() }
        try process.run()

        let reader = pipe.fileHandleForReading
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var bytes = [UInt8](repeating: 0, count: 16384)
        var tail = Data()
        var stopTime: DispatchTime?
        var closed = false
        var stopped = false
        while !stopped || !closed {
            if Task.isCancelled, !stopped, process.isRunning {
                if let stopTime {
                    if DispatchTime.now() > stopTime { kill(process.processIdentifier, SIGKILL) }
                } else {
                    process.terminate()
                    stopTime = .now() + 2
                }
            }
            if !stopped {
                stopped = exit.wait(timeout: closed ? .now() + .milliseconds(80) : .now()) == .success
            }
            if closed { continue }
            let ready = poll(&descriptor, 1, stopped ? 0 : 80)
            if ready < 0 && errno == EINTR { continue }
            if ready <= 0 {
                if stopped || ready < 0 { closed = true }
                continue
            }
            let count = read(descriptor.fd, &bytes, bytes.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 {
                closed = true
                continue
            }
            tail.append(contentsOf: bytes.prefix(count))
            if tail.count > 131072 { tail.removeFirst(tail.count - 131072) }
        }
        try Task.checkCancellation()
        return MergeProcessResult(status: process.terminationStatus, stderr: String(decoding: tail, as: UTF8.self))
    }

    public static func usefulError(from stderr: String) -> String {
        let lines = stderr
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let interesting = lines.filter { line in
            let lower = line.lowercased()
            return lower.contains("error") || lower.contains("invalid")
                || lower.contains("does not contain") || lower.contains("stream map")
                || lower.contains("failed")
        }
        return String((interesting.last ?? lines.suffix(4).joined(separator: "\n")).prefix(600))
    }
}

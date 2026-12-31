import AVFoundation
import Foundation
import VideoAudioMergerCore

@main
enum VideoAudioMergerCheck {
    static func main() {
        var failures = 0
        var checks = 0

        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            if !condition() {
                failures += 1
                print("FAIL: \(message)")
            }
        }

        func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
            checks += 1
            if actual != expected {
                failures += 1
                print("FAIL: \(message) (got \(actual), expected \(expected))")
            }
        }

        expectEqual(FileRoleGuess.role(for: file("clip.m4a")), .audio, "m4a is audio")
        expectEqual(FileRoleGuess.role(for: file("clip.aac")), .audio, "aac is audio")
        expectEqual(FileRoleGuess.role(for: file("stream_audio.m4s")), .audio, "audio hint")
        expectEqual(FileRoleGuess.role(for: file("stream_video.m4s")), .video, "video hint")
        expectEqual(FileRoleGuess.role(for: file("avc1-1080p.m4s")), .video, "avc hint")
        expectEqual(FileRoleGuess.role(for: file("a1b2c3d4.m4s")), .unknown, "hash name is unknown")

        let ignored = InputAssigner.assign(urls: [file("notes.txt"), file("photo.png")])
        expect(ignored.video == nil && ignored.audio == nil, "unsupported files ignored")

        let reversed = InputAssigner.assign(
            urls: [file("audio.m4a"), file("visual.mp4")],
            existing: InputAssignment(video: file("old.mp4"), audio: file("old.m4a")),
            preferredSlot: .video
        )
        expectEqual(reversed.audio, file("audio.m4a"), "pair replaces both slots even in reverse order")
        expectEqual(reversed.video, file("visual.mp4"), "video selected from pair")
        let named = InputAssigner.assign(urls: [file("video.m4s"), file("audio.m4s")])
        expectEqual(named.video?.lastPathComponent, Optional("video.m4s"), "named video slot")
        expectEqual(named.audio?.lastPathComponent, Optional("audio.m4s"), "named audio slot")

        let unnamed = InputAssigner.assign(urls: [file("1111.m4s"), file("2222.m4s")])
        expectEqual(unnamed.video?.lastPathComponent, Optional("1111.m4s"), "first unnamed file is video")
        expectEqual(unnamed.audio?.lastPathComponent, Optional("2222.m4s"), "second unnamed file is audio")

        let forced = InputAssigner.assign(urls: [file("audio.m4s")], preferredSlot: .video)
        expectEqual(forced.video?.lastPathComponent, Optional("audio.m4s"), "preferred video slot overrides name")
        expect(forced.audio == nil, "preferred video slot leaves audio empty")

        let twoOnVideo = InputAssigner.assign(
            urls: [file("aaaa.m4s"), file("bbbb.m4s")],
            preferredSlot: .video
        )
        expectEqual(twoOnVideo.video?.lastPathComponent, Optional("aaaa.m4s"), "first file fills preferred slot")
        expectEqual(twoOnVideo.audio?.lastPathComponent, Optional("bbbb.m4s"), "second file fills remaining slot")

        let existing = InputAssigner.assign(
            urls: [file("track_audio.m4s")],
            existing: InputAssignment(video: file("keep-video.m4s"))
        )
        expectEqual(existing.video?.lastPathComponent, Optional("keep-video.m4s"), "existing video preserved")
        expectEqual(existing.audio?.lastPathComponent, Optional("track_audio.m4s"), "new audio assigned")

        let inputFlags = ["-protocol_whitelist", "file", "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,aac"]
        let command = MergeCommand.mux(
            ffmpegPath: file("ffmpeg").path,
            video: file("video.m4s"),
            audio: file("audio.m4s"),
            output: file("merged.mp4")
        )
        expectEqual(command.executable, file("ffmpeg").path, "ffmpeg path")
        expect(command.arguments.contains("copy"), "uses stream copy")
        expect(command.arguments.contains("0:V:0"), "maps video from first input")
        expect(command.arguments.contains("1:a:0"), "maps audio from second input")
        expectEqual(command.arguments.last, file("merged.mp4").path, "output path last")

        expectEqual(
            MergeCommand.inputArguments(for: file("clip.m4s"), forceMP4: true),
            inputFlags + ["-f", "mp4", "-i", file("clip.m4s").path],
            "m4s uses mp4 demuxer"
        )
        expectEqual(
            MergeCommand.inputArguments(for: file("clip.webm"), forceMP4: true),
            inputFlags + ["-i", file("clip.webm").path],
            "webm does not force mp4"
        )
        expectEqual(
            MediaFile.defaultOutputURL(video: file("video.m4s")).path,
            file("video_merged.mp4").path,
            "default output beside video"
        )

        let stderr = """
        frame=1
        [mp4 @ 0x0] Could not find codec parameters
        Error: video.m4s: Invalid data found when processing input
        """
        expect(Merger.usefulError(from: stderr).contains("Invalid data"), "prefers error line")

        expect(command.arguments.contains("-n") && !command.arguments.contains("-y"), "no overwrite")
        expect(command.arguments.contains("-map_metadata:s"), "stream tags disabled")
        expect(command.arguments.contains("-map_chapters"), "chapters disabled")
        expectEqual(command.arguments.filter { $0 == "-protocol_whitelist" }.count, 2, "both protocols limited")
        expectEqual(command.arguments.filter { $0 == "-format_whitelist" }.count, 2, "both formats limited")
        expect(!MediaFile.usesMP4Demuxer(file("clip.aac")), "raw AAC is not MP4")
        expect(FFmpegLocator.validated(nil) == nil, "no tool selected")
        expect(FFmpegLocator.validated(file("missing/ffmpeg")) == nil, "missing tool")
        expect(FFmpegLocator.validated(URL(fileURLWithPath: "/bin/sh")) == nil, "wrong tool name")
        expect(!MediaFile.isReadableMedia(URL(string: "https://example.invalid/a.mp4")!), "no remote input")

        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let fm = FileManager.default
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: directory) }
            let input = directory.appendingPathComponent("input.mp4")
            let audio = directory.appendingPathComponent("track.m4a")
            let output = directory.appendingPathComponent("output.mp4")
            let link = directory.appendingPathComponent("alias.mp4")
            let sentinel = Data("keep".utf8)
            try sentinel.write(to: input)
            try sentinel.write(to: audio)
            try fm.createSymbolicLink(at: link, withDestinationURL: input)
            expect(!MediaFile.isReadableMedia(link), "reject linked media")
            let fail = Merger { command in
                let path = URL(fileURLWithPath: command.arguments.last!)
                try Data("partial".utf8).write(to: path)
                return .init(status: 1, stderr: "Error: stream map failed")
            }
            func tryMerge(_ merger: Merger, _ url: URL) -> Bool {
                do {
                    try merger.merge(video: input, audio: audio, output: url, ffmpeg: file("ffmpeg"))
                    return true
                } catch { return false }
            }
            expect(!tryMerge(fail, input), "protect original")
            expect(!tryMerge(fail, link), "protect link")
            expect(!tryMerge(fail, output), "failure reported")
            expect(!fm.fileExists(atPath: output.path), "no partial export")
            let noFile = Merger { _ in .init(status: 0, stderr: "") }
            expect(!tryMerge(noFile, output), "success with missing export rejected")
            let malformed = Merger { command in
                if command.arguments.contains("-n") {
                    try Data("invalid".utf8).write(to: URL(fileURLWithPath: command.arguments.last!))
                }
                return .init(status: 0, stderr: "")
            }
            expect(!tryMerge(malformed, output), "malformed MP4 refused after zero exit")
            expect(!fm.fileExists(atPath: output.path), "malformed export discarded")
            let collision = Merger { command in
                if command.arguments.contains("-n") {
                    try Data("\0\0\0 ftypisom".utf8).write(to: URL(fileURLWithPath: command.arguments.last!))
                    try sentinel.write(to: output)
                    return .init(status: 0, stderr: "")
                }
                return .init(status: 1, stderr: "Duration: 00:00:01.00\n Stream #0:0: Video: h264\n Stream #0:1: Audio: aac")
            }
            expect(!tryMerge(collision, output), "late collision rejected")
            expectEqual(try Data(contentsOf: output), sentinel, "late file preserved")
            expectEqual(try Data(contentsOf: input), sentinel, "original preserved")
            expectEqual(try fm.contentsOfDirectory(atPath: directory.path).count, 4, "staging removed")

            let noisy = try Merger.run(.init(executable: "/bin/sh", arguments: [
                "-c", "i=0; while [ $i -lt 10000 ]; do echo many-diagnostic-bytes >&2; i=$((i+1)); done; echo done >&2",
            ]))
            expect(noisy.stderr.hasSuffix("done\n") && noisy.stderr.utf8.count <= 131072, "large stderr drained and capped")
        } catch {
            failures += 1
            print("FAIL: file protection tests \(error)")
        }

        let aligned = SyncLayout(audioDelay: 0, videoDuration: 10, audioDuration: 8)
        expectEqual(aligned.overlapDuration, 8.0, "aligned overlap is shorter stream")
        expectEqual(aligned.compositionVideoStart, 0.0, "video starts at 0 when audio is not early")
        expectEqual(aligned.compositionAudioStart, 0.0, "audio starts at 0 when delay is 0")

        let delayedAudio = SyncLayout(audioDelay: 1.5, videoDuration: 10, audioDuration: 8)
        expectEqual(delayedAudio.overlap?.lowerBound, Optional(1.5), "overlap starts when delayed audio begins")
        expectEqual(delayedAudio.overlap?.upperBound, Optional(9.5), "overlap ends when audio ends")
        expectEqual(delayedAudio.compositionAudioStart, 1.5, "composition delays audio")
        expectEqual(delayedAudio.compositionVideoStart, 0.0, "video stays at 0")

        let earlyAudio = SyncLayout(audioDelay: -2, videoDuration: 10, audioDuration: 8)
        expectEqual(earlyAudio.displayStart, -2.0, "timeline shows audio overhang")
        expectEqual(earlyAudio.compositionVideoStart, 2.0, "composition delays video")
        expectEqual(earlyAudio.compositionAudioStart, 0.0, "audio starts composition")
        expectEqual(earlyAudio.overlapDuration, 6.0, "early audio overhang is outside the video")

        let noOverlap = SyncLayout(audioDelay: 12, videoDuration: 10, audioDuration: 1)
        expect(noOverlap.overlap == nil, "non-overlapping offset has no overlap")

        let mapped = SyncLayout(audioDelay: 0, videoDuration: 10, audioDuration: 10)
        let x = mapped.x(forTime: 5, width: 200)
        expectEqual(x, 100.0, "midpoint maps to half width")
        expectEqual(mapped.time(forX: x, width: 200), 5.0, "time mapping inverts")
        expectEqual(SyncLayout.formatSeconds(0), "0.000 s", "zero offset format")
        expectEqual(SyncLayout.formatSeconds(0.12), "+0.120 s", "positive offset format")
        expectEqual(SyncLayout.formatSeconds(-0.05), "-0.050 s", "negative offset format")
        expectEqual(SyncLayout.clampDelay(50, videoDuration: 4, audioDuration: 3), 4.0, "clamp to longer duration")

        let peaks = WaveformPeaks.downsample([0, 1, 0, -2], count: 2)
        expectEqual(peaks, [Float(1), Float(2)], "bucket takes absolute peak")
        expect(WaveformPeaks.downsample([], count: 10).isEmpty, "empty samples stay empty")
        expectEqual(WaveformPeaks.pcmSampleRate(forDuration: 0.25), 4000, "short media uses max pcm rate")
        expectEqual(WaveformPeaks.pcmSampleRate(forDuration: 100), 80, "long media uses min pcm rate")

        let probeText = """
        Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'clip.mp4':
          Duration: 00:01:05.25, start: 0.000000, bitrate: 128 kb/s
          Stream #0:0(und): Video: h264, yuv420p, 1920x1080, 30 fps, 30 tbr
          Stream #0:1(und): Audio: aac (LC), 44100 Hz, stereo
        """
        let probe = FFmpegProbe.parse(probeText)
        let fake = FFmpegProbe.parse("title : Video: example Audio: example")
        expect(!fake.hasAudio && !fake.hasVideo, "metadata is not a track")
        expectEqual(probe.duration, 65.25, "parses ffmpeg duration")
        expectEqual(probe.frameRate, 30.0, "parses fps")
        expect(probe.hasVideo && probe.hasAudio, "detects video and audio")

        let delayedMux = MergeCommand.mux(
            ffmpegPath: file("ffmpeg").path,
            video: file("video.m4s"),
            audio: file("audio.m4s"),
            output: file("merged.mp4"),
            audioDelaySeconds: 0.25
        )
        expect(delayedMux.arguments.contains("-itsoffset"), "positive delay uses itsoffset")
        expect(delayedMux.arguments.contains("0.2500"), "formats audio delay")
        if let offsetIndex = delayedMux.arguments.firstIndex(of: "-itsoffset"),
           let firstInput = delayedMux.arguments.firstIndex(of: "-i"),
           let secondInput = delayedMux.arguments.lastIndex(of: "-i") {
            expect(offsetIndex > firstInput && offsetIndex < secondInput, "positive delay is applied to audio input")
        } else {
            failures += 1
            print("FAIL: could not locate itsoffset around inputs")
        }

        let earlyMux = MergeCommand.mux(
            ffmpegPath: file("ffmpeg").path,
            video: file("video.m4s"),
            audio: file("audio.m4s"),
            output: file("merged.mp4"),
            audioDelaySeconds: -0.5
        )
        if let offsetIndex = earlyMux.arguments.firstIndex(of: "-itsoffset"),
           let firstInput = earlyMux.arguments.firstIndex(of: "-i") {
            expect(offsetIndex < firstInput, "negative delay is applied to video input")
            expect(earlyMux.arguments.contains("0.5000"), "formats video delay")
        } else {
            failures += 1
            print("FAIL: missing video itsoffset")
        }

        let zeroMux = MergeCommand.mux(
            ffmpegPath: file("ffmpeg").path,
            video: file("video.m4s"),
            audio: file("audio.m4s"),
            output: file("merged.mp4"),
            audioDelaySeconds: 0
        )
        expect(!zeroMux.arguments.contains("-itsoffset"), "zero delay stays stream copy only")

        let previewVideo = MergeCommand.previewVideo(
            ffmpegPath: file("ffmpeg").path,
            input: file("video.m4s"),
            output: file("preview-video.mp4"),
            encoder: .x264,
            forceMP4: true
        )
        expect(previewVideo.arguments.contains("libx264"), "preview video transcodes to H.264")
        expect(previewVideo.arguments.contains("scale=640:-2"), "preview video is downscaled")
        expect(previewVideo.arguments.contains("-an"), "preview video drops audio")

        let slow = Task.detached { try Merger.run(.init(executable: "/bin/sleep", arguments: ["10"])) }
        Thread.sleep(forTimeInterval: 0.1)
        slow.cancel()
        let canceled = DispatchSemaphore(value: 0)
        Task.detached {
            do { _ = try await slow.value }
            catch is CancellationError { canceled.signal() }
            catch {}
        }
        expect(canceled.wait(timeout: .now() + 4) == .success, "slow worker stops on cancellation")

        if let ffmpeg = locateFFmpeg() {
            do {
                try runIntegration(ffmpeg: ffmpeg)
                print("PASS: integration mux")
                try runOffsetIntegration(ffmpeg: ffmpeg)
                print("PASS: positive and negative offsets verified in output")
                try runAdverseIntegration(ffmpeg: ffmpeg)
                print("PASS: AAC, fallback, metadata, invalid input, wrong tracks and preservation")
                try runPreviewIntegration(ffmpeg: ffmpeg)
                print("PASS: preview waveform and filmstrip")
            } catch {
                failures += 1
                print("FAIL: integration mux \(error)")
            }
        } else {
            if ProcessInfo.processInfo.environment["VIDEO_AUDIO_MERGER_FFMPEG"] != nil {
                failures += 1
                print("FAIL: invalid VIDEO_AUDIO_MERGER_FFMPEG")
            } else {
                print("SKIP: integration tests require VIDEO_AUDIO_MERGER_FFMPEG")
            }
        }

        if failures > 0 {
            print("\(failures) check(s) failed")
            exit(1)
        }
        print("Passed \(checks) checks")
    }
}

private func file(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(name)
}

private func locateFFmpeg() -> URL? {
    guard let path = ProcessInfo.processInfo.environment["VIDEO_AUDIO_MERGER_FFMPEG"] else { return nil }
    return FFmpegLocator.validated(URL(fileURLWithPath: path))
}

private func runIntegration(ffmpeg: URL) throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("video-merge-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let video = directory.appendingPathComponent("video.m4s")
    let audio = directory.appendingPathComponent("audio.m4s")
    let output = directory.appendingPathComponent("merged.mp4")

    try run(ffmpeg, [
        "-hide_banner", "-nostdin", "-y",
        "-f", "lavfi", "-i", "color=c=black:s=64x64:d=0.3",
        "-c:v", "mpeg4",
        "-f", "mp4",
        video.path,
    ])
    try run(ffmpeg, [
        "-hide_banner", "-nostdin", "-y",
        "-f", "lavfi", "-i", "sine=frequency=440:duration=0.3",
        "-c:a", "aac",
        "-f", "mp4",
        audio.path,
    ])
    try Merger.live.merge(video: video, audio: audio, output: output, ffmpeg: ffmpeg)

    guard FileManager.default.fileExists(atPath: output.path) else {
        throw MergeError.ffmpegFailed("merged file was not created")
    }

    let probe = try Merger.run(
        MergeCommand(executable: ffmpeg.path, arguments: ["-hide_banner", "-i", output.path])
    )
    let combined = probe.stderr.lowercased()
    if !combined.contains("video: mpeg4") || !combined.contains("audio: aac") {
        throw MergeError.ffmpegFailed("output is missing video or audio:\n\(probe.stderr)")
    }
}

private func runOffsetIntegration(ffmpeg: URL) throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("video-merge-offset-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let video = directory.appendingPathComponent("video.m4s")
    let audio = directory.appendingPathComponent("audio.m4s")
    try writeShortMedia(ffmpeg: ffmpeg, video: video, audio: audio, duration: 1.0)
    for delay in [0.2, -0.32] {
        let output = directory.appendingPathComponent("offset\(delay).mp4")
        try Merger.live.merge(video: video, audio: audio, output: output, ffmpeg: ffmpeg, audioDelaySeconds: delay)
        let box = ErrorBox()
        let signal = DispatchSemaphore(value: 0)
        Task.detached {
            defer { signal.signal() }
            do {
                let asset = AVURLAsset(url: output)
                func start(_ kind: AVMediaType) async throws -> Double {
                    guard let track = try await asset.loadTracks(withMediaType: kind).first,
                          let segment = try await track.load(.segments).first(where: { !$0.isEmpty })
                    else { throw MergeError.ffmpegFailed("Missing track in delayed export") }
                    return segment.timeMapping.target.start.seconds
                }
                let observed = try await start(.audio) - start(.video)
                guard abs(observed - delay) < 0.04 else {
                    throw MergeError.ffmpegFailed("Expected offset \(delay), observed \(observed)")
                }
            } catch { box.error = error }
        }
        guard signal.wait(timeout: .now() + 10) == .success else {
            throw MergeError.ffmpegFailed("Timed out checking track offsets")
        }
        if let error = box.error { throw error }
    }
}

private func runAdverseIntegration(ffmpeg: URL) throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let video = dir.appendingPathComponent("- test '•' [1].mov")
    let audio = dir.appendingPathComponent("track.aac")
    try run(ffmpeg, [
        "-nostdin", "-f", "lavfi", "-i", "testsrc2=s=160x90:d=1.5",
        "-metadata", "title=EXAMPLE-TAG", "-metadata", "artist=EXAMPLE-CREATOR",
        "-metadata:s:v:0", "handler_name=EXAMPLE-HANDLER", "-c:v", "mpeg4", video.path,
    ])
    try run(ffmpeg, [
        "-nostdin", "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
        "-c:a", "aac", "-f", "adts", audio.path,
    ])
    let original = try Data(contentsOf: video)
    let sound = try Data(contentsOf: audio)
    guard original.range(of: Data("EXAMPLE-".utf8)) != nil else {
        throw MergeError.ffmpegFailed("Synthetic metadata fixture absent")
    }
    let output = dir.appendingPathComponent("new output.mp4")
    try Merger.live.merge(video: video, audio: audio, output: output, ffmpeg: ffmpeg)
    let bytes = try Data(contentsOf: output)
    guard bytes.range(of: Data("EXAMPLE-".utf8)) == nil else {
        throw MergeError.ffmpegFailed("Test tags leaked into export")
    }
    let disguised = dir.appendingPathComponent("raw.m4s")
    try sound.write(to: disguised)
    try Merger.live.merge(video: video, audio: disguised, output: dir.appendingPathComponent("retry.mp4"), ffmpeg: ffmpeg)
    let broken = dir.appendingPathComponent("broken.mp4")
    try Data("invalid input".utf8).write(to: broken)
    let invalid = dir.appendingPathComponent("invalid.mp4")
    for pair in [(video, video), (audio, audio), (broken, audio), (video, broken)] {
        do {
            try Merger.live.merge(video: pair.0, audio: pair.1, output: invalid, ffmpeg: ffmpeg)
        } catch {
            if !fm.fileExists(atPath: invalid.path) { continue }
        }
        throw MergeError.ffmpegFailed("Invalid input should not produce an export")
    }
    let leftovers = try fm.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".videoaudiomerger-") }
    guard try Data(contentsOf: video) == original, try Data(contentsOf: audio) == sound, leftovers.isEmpty else {
        throw MergeError.ffmpegFailed("Sources changed or temporary files remained")
    }
}

private func runPreviewIntegration(ffmpeg: URL) throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("video-merge-preview-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let video = directory.appendingPathComponent("video.m4s")
    let audio = directory.appendingPathComponent("audio.m4s")
    let work = directory.appendingPathComponent("work", isDirectory: true)
    try writeShortMedia(ffmpeg: ffmpeg, video: video, audio: audio, duration: 1.0)
    let bundle = try PreviewLoader(ffmpeg: ffmpeg).load(video: video, audio: audio, workDirectory: work)
    if bundle.peaks.filter({ $0 > 0.002 }).count < 100 {
        throw MergeError.ffmpegFailed("waveform peaks were empty")
    }
    if bundle.thumbnailPaths.isEmpty {
        throw MergeError.ffmpegFailed("filmstrip thumbnails were empty")
    }
    if bundle.videoDuration < 0.5 || bundle.audioDuration < 0.5 {
        throw MergeError.ffmpegFailed("preview durations were too short")
    }
    try assertPreviewPlayable(bundle.remuxedVideo)
    let marker = work.appendingPathComponent("keep.txt")
    try Data("keep".utf8).write(to: marker)
    do {
        _ = try PreviewLoader(ffmpeg: ffmpeg).load(video: video, audio: audio, workDirectory: work)
        throw MergeError.ffmpegFailed("Reused an existing preview directory")
    } catch let error as CocoaError where error.code == .fileWriteFileExists {
        guard try Data(contentsOf: marker) == Data("keep".utf8) else {
            throw MergeError.ffmpegFailed("Existing preview folder changed")
        }
    }
}

private func assertPreviewPlayable(_ url: URL) throws {
    let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    let box = ErrorBox()
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached {
        defer { semaphore.signal() }
        do {
            let playable = try await asset.load(.isPlayable)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            if !playable || tracks.isEmpty {
                box.error = MergeError.ffmpegFailed("AVFoundation cannot play the preview video")
            }
        } catch {
            box.error = error
        }
    }
    if semaphore.wait(timeout: .now() + 10) == .timedOut {
        throw MergeError.ffmpegFailed("timed out checking preview playback")
    }
    if let error = box.error {
        throw error
    }
}

private final class ErrorBox: @unchecked Sendable {
    var error: (any Error)?
}

private func writeShortMedia(ffmpeg: URL, video: URL, audio: URL, duration: Double) throws {
    let seconds = String(format: "%.2f", duration)
    try run(ffmpeg, [
        "-hide_banner", "-nostdin", "-y",
        "-f", "lavfi", "-i", "color=c=black:s=64x64:d=\(seconds)",
        "-c:v", "mpeg4",
        "-f", "mp4",
        video.path,
    ])
    try run(ffmpeg, [
        "-hide_banner", "-nostdin", "-y",
        "-f", "lavfi", "-i", "sine=frequency=440:duration=\(seconds)",
        "-c:a", "aac",
        "-f", "mp4",
        audio.path,
    ])
}

private func run(_ ffmpeg: URL, _ arguments: [String]) throws {
    let result = try Merger.run(MergeCommand(executable: ffmpeg.path, arguments: arguments))
    if result.status != 0 {
        throw MergeError.ffmpegFailed(Merger.usefulError(from: result.stderr))
    }
}

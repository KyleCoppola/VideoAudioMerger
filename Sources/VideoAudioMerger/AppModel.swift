import AppKit
import Foundation
import UniformTypeIdentifiers
import VideoAudioMergerCore

struct SyncSession {
    var remuxedVideo: URL
    var remuxedAudio: URL
    var videoDuration: Double
    var audioDuration: Double
    var frameRate: Double
    var peaks: [Float]
    var thumbnails: [NSImage]
}

@MainActor
@Observable
final class AppModel {
    var videoURL: URL?
    var audioURL: URL?
    var isMerging = false
    var isAnalyzing = false
    var status = "Drop video and audio files"
    var errorMessage: String?
    var lastOutput: URL?
    var isDropTargeted = false
    var audioDelay = 0.0
    var session: SyncSession?
    var currentDisplayTime = 0.0
    var isPlaying = false

    let previewPlayer = PreviewPlayer()
    private let merger: Merger
    private(set) var ffmpegURL: URL?
    var showingHelp = false
    private var exportTask: Task<Void, Error>?
    private var loadTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var workDirectory: URL?

    init(merger: Merger = .live, ffmpegURL: URL? = nil) {
        self.merger = merger
        self.ffmpegURL = ffmpegURL
        if ffmpegURL == nil {
            status = "Choose FFmpeg to enable previews and export."
        }
        previewPlayer.onTime = { [weak self] seconds in
            self?.handlePlayerTime(seconds)
        }
        previewPlayer.onEnded = { [weak self] in
            self?.isPlaying = false
        }
        previewPlayer.onError = { [weak self] message in
            self?.errorMessage = message
        }
    }

    var canMerge: Bool {
        hasBothInputs && !isMerging && !isAnalyzing && ffmpegURL != nil
            && (layout?.overlapDuration ?? 1) > 0
    }

    var hasBothInputs: Bool {
        videoURL != nil && audioURL != nil
    }

    var layout: SyncLayout? {
        guard let session else { return nil }
        return SyncLayout(
            audioDelay: audioDelay,
            videoDuration: session.videoDuration,
            audioDuration: session.audioDuration
        )
    }

    var overlapLabel: String {
        guard let layout else { return "" }
        let overlap = layout.overlapDuration
        if overlap <= 0 {
            return "No overlap"
        }
        return "Overlap \(SyncLayout.formatSeconds(overlap).replacingOccurrences(of: "+", with: ""))"
    }

    func chooseTool() {
        guard !isMerging else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose your FFmpeg executable"
        panel.message = "Select a trusted executable named ffmpeg. Use ⇧⌘G to enter its location."
        panel.prompt = "Use FFmpeg"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        guard panel.runModal() == .OK else { return }
        selectTool(panel.url)
    }

    func selectTool(_ url: URL?) {
        guard !isMerging else { return }
        guard let tool = FFmpegLocator.validated(url) else {
            errorMessage = MergeError.ffmpegNotFound.localizedDescription
            return
        }
        ffmpegURL = tool
        errorMessage = nil
        lastOutput = nil
        resetSync()
        refreshStatus()
        reloadPreview()
    }

    func chooseInput(_ slot: FileRole) {
        guard !isMerging else { return }
        let panel = NSOpenPanel()
        panel.title = slot == .video ? "Choose video" : "Choose audio"
        panel.allowedContentTypes = MediaFile.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        handleDroppedURLs(panel.urls, slot: slot)
    }

    func clearVideo() {
        guard !isMerging else { return }
        previewPlayer.pause()
        videoURL = nil
        errorMessage = nil
        lastOutput = nil
        resetSync()
        refreshStatus()
    }

    func clearAudio() {
        guard !isMerging else { return }
        previewPlayer.pause()
        audioURL = nil
        errorMessage = nil
        lastOutput = nil
        resetSync()
        refreshStatus()
    }

    func swap() {
        guard !isMerging else { return }
        previewPlayer.pause()
        let previousVideo = videoURL
        videoURL = audioURL
        audioURL = previousVideo
        errorMessage = nil
        lastOutput = nil
        resetSync()
        refreshStatus()
        reloadPreview()
    }

    func handleDroppedURLs(_ urls: [URL], slot: FileRole?) {
        guard !isMerging else { return }
        errorMessage = nil
        lastOutput = nil

        let media = urls.filter { MediaFile.isReadableMedia($0) }
        guard !media.isEmpty, media.count == urls.count, media.count <= 2 else {
            errorMessage = "Choose one or two readable media files. See Help for supported formats."
            return
        }

        let assigned = InputAssigner.assign(
            urls: media,
            existing: InputAssignment(video: videoURL, audio: audioURL),
            preferredSlot: slot
        )
        videoURL = assigned.video
        audioURL = assigned.audio
        resetSync()
        refreshStatus()
        reloadPreview()
    }

    func setAudioDelay(_ value: Double, rebuildPlayer: Bool) {
        guard !isMerging, let session, value.isFinite else { return }
        lastOutput = nil
        errorMessage = nil
        audioDelay = SyncLayout.clampDelay(
            value, videoDuration: session.videoDuration, audioDuration: session.audioDuration
        )
        if rebuildPlayer {
            schedulePlayerRebuild()
        }
        refreshStatus()
    }

    func nudge(seconds: Double) {
        setAudioDelay(audioDelay + seconds, rebuildPlayer: true)
    }

    func nudgeFrames(_ frames: Double) {
        let rate = session?.frameRate ?? 30
        guard rate > 0 else { return }
        nudge(seconds: frames / rate)
    }

    func resetOffset() {
        setAudioDelay(0, rebuildPlayer: true)
    }

    func togglePlayback() {
        guard !isMerging, session != nil else { return }
        if isPlaying {
            previewPlayer.pause()
            isPlaying = false
        } else {
            if let layout, currentDisplayTime >= layout.displayEnd - 0.03 {
                seek(toDisplayTime: layout.displayStart)
            }
            previewPlayer.play()
            isPlaying = true
        }
    }

    func seek(toDisplayTime time: Double) {
        guard let layout else { return }
        currentDisplayTime = min(max(time, layout.displayStart), layout.displayEnd)
        previewPlayer.seek(toCompositionTime: layout.compositionTime(forDisplayTime: currentDisplayTime))
    }

    func commitDelay() {
        schedulePlayerRebuild()
    }

    func merge() async {
        guard canMerge, let videoURL else { return }

        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.mpeg4Movie]
        savePanel.nameFieldStringValue = MediaFile.defaultOutputURL(video: videoURL).lastPathComponent
        savePanel.directoryURL = videoURL.deletingLastPathComponent()
        savePanel.canCreateDirectories = true
        savePanel.title = "Save merged MP4"
        savePanel.prompt = "Export"
        savePanel.message = "Choose a new name. Existing files are protected."
        let validator = NewFileValidator()
        savePanel.delegate = validator
        defer { withExtendedLifetime(validator) {} }

        guard savePanel.runModal() == .OK, let outputURL = savePanel.url else {
            return
        }

        await export(to: outputURL)
    }

    func export(to outputURL: URL) async {
        guard canMerge, let videoURL, let audioURL, let ffmpegURL else { return }
        previewPlayer.pause()
        isPlaying = false
        isMerging = true
        status = "Merging…"
        errorMessage = nil
        lastOutput = nil

        let merger = self.merger
        let delay = audioDelay
        let task = Task.detached(priority: .userInitiated) {
            try merger.merge(
                video: videoURL, audio: audioURL, output: outputURL,
                ffmpeg: ffmpegURL, audioDelaySeconds: delay
            )
        }
        exportTask = task
        do {
            try await task.value
            lastOutput = outputURL
            status = "Saved \(outputURL.lastPathComponent)"
        } catch is CancellationError {
            status = "Export canceled"
        } catch {
            errorMessage = error.localizedDescription
            status = "Merge failed"
        }
        exportTask = nil
        isMerging = false
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    func skipPreview() {
        guard isAnalyzing else { return }
        resetSync()
        status = "Preview skipped. Export will use the original timing."
    }

    func shutdown() async {
        let loading = loadTask
        let exporting = exportTask
        exporting?.cancel()
        resetSync()
        await loading?.value
        _ = await exporting?.result
    }

    func revealLastOutput() {
        guard let lastOutput else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastOutput])
    }

    private func reloadPreview() {
        loadTask?.cancel()
        rebuildTask?.cancel()
        previewPlayer.teardown()
        session = nil
        isPlaying = false
        currentDisplayTime = 0
        audioDelay = 0

        guard let videoURL, let audioURL, let ffmpegURL else {
            isAnalyzing = false
            return
        }

        isAnalyzing = true
        status = "Building preview…"
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("videoaudiomerger-\(UUID().uuidString)", isDirectory: true)
        // A superseded task owns its temporary files until its child process has stopped.
        let previous = loadTask
        loadTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                let worker = Task.detached(priority: .userInitiated) {
                    try PreviewLoader(ffmpeg: ffmpegURL).load(
                        video: videoURL, audio: audioURL, workDirectory: work
                    )
                }
                let bundle = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard let self, !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: work)
                    return
                }
                replaceWorkDirectory(with: work)
                apply(bundle)
            } catch {
                guard !Task.isCancelled else { return }
                self?.isAnalyzing = false
                self?.errorMessage = "Preview unavailable. \(error.localizedDescription)"
                self?.status = "Try exporting with the original timing."
            }
        }
    }

    private func apply(_ bundle: PreviewBundle) {
        let thumbnails = bundle.thumbnailPaths.compactMap { NSImage(contentsOf: $0) }
        session = SyncSession(
            remuxedVideo: bundle.remuxedVideo,
            remuxedAudio: bundle.remuxedAudio,
            videoDuration: bundle.videoDuration,
            audioDuration: bundle.audioDuration,
            frameRate: bundle.frameRate,
            peaks: bundle.peaks,
            thumbnails: thumbnails
        )
        isAnalyzing = false
        currentDisplayTime = 0
        refreshStatus()
        rebuildTask = Task { await rebuildPlayer(resume: false) }
    }

    private func schedulePlayerRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            await self?.rebuildPlayer(resume: true)
        }
    }

    private func rebuildPlayer(resume: Bool) async {
        guard let session, let layout else { return }
        let resumeTime = resume ? currentDisplayTime : nil
        await previewPlayer.rebuild(
            video: session.remuxedVideo,
            audio: session.remuxedAudio,
            layout: layout,
            resumeDisplayTime: resumeTime
        )
        if !Task.isCancelled && isPlaying {
            previewPlayer.play()
        }
    }

    private func handlePlayerTime(_ compositionSeconds: Double) {
        guard let layout else { return }
        currentDisplayTime = layout.displayTime(forCompositionTime: compositionSeconds)
    }

    private func resetSync() {
        loadTask?.cancel()
        rebuildTask?.cancel()
        previewPlayer.teardown()
        session = nil
        isAnalyzing = false
        isPlaying = false
        audioDelay = 0
        currentDisplayTime = 0
        replaceWorkDirectory(with: nil)
    }

    private func replaceWorkDirectory(with url: URL?) {
        if let workDirectory {
            try? FileManager.default.removeItem(at: workDirectory)
        }
        workDirectory = url
    }

    private func refreshStatus() {
        guard ffmpegURL != nil else {
            status = "Choose FFmpeg to enable previews and export."
            return
        }
        if layout?.overlap == nil, session != nil {
            status = "Adjust the offset until the tracks overlap."
            return
        }
        switch (videoURL, audioURL) {
        case (nil, nil):
            status = "Drop video and audio files"
        case (nil, _):
            status = "Drop a video file"
        case (_, nil):
            status = "Drop an audio file"
        default:
            if isAnalyzing {
                status = "Building preview…"
            } else if audioDelay == 0 {
                status = "Ready to merge"
            } else {
                status = "Ready to merge at \(SyncLayout.formatSeconds(audioDelay))"
            }
        }
    }
}

@MainActor
enum DropReader {
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers.prefix(3) where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let url = await loadURL(from: provider) {
                urls.append(url)
            }
        }
        return urls
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                continuation.resume(returning: data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
            }
        }
    }
}

@MainActor
private final class NewFileValidator: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, validate url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            throw MergeError.ffmpegFailed("That name is taken. Choose a new filename to keep both files.")
        }
    }
}

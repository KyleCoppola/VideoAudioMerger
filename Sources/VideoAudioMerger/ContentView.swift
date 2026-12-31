import SwiftUI
import UniformTypeIdentifiers
import VideoAudioMergerCore

struct ContentView: View {
    @Bindable var model: AppModel
    @FocusState private var timelineFocused: Bool
    private var editing: Bool { model.hasBothInputs && model.ffmpegURL != nil }

    var body: some View {
        VStack(spacing: 18) {
            header
            HStack(spacing: 14) {
                source(.video, title: "Video", url: model.videoURL, symbol: "film", tint: .blue)
                source(.audio, title: "Audio", url: model.audioURL, symbol: "waveform", tint: .purple)
            }
            .disabled(model.isMerging)
            if editing {
                workspace
                    .disabled(model.isMerging)
            } else {
                setup
            }
            Divider()
            footer
        }
        .padding(24)
        .frame(minWidth: 840, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDrop(of: [UTType.fileURL], isTargeted: $model.isDropTargeted) { providers in
            receive(providers, slot: nil)
        }
        .overlay {
            if model.isDropTargeted {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(6).allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $model.showingHelp) { HelpView() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13)
                    .fill(LinearGradient(colors: [.indigo, Color(red: 0.09, green: 0.14, blue: 0.35)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                HStack(spacing: 1) {
                    Image(systemName: "play.fill").foregroundStyle(.white)
                    Image(systemName: "waveform").foregroundStyle(.mint)
                }
                .font(.system(size: 15, weight: .semibold))
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Video Audio Merger").font(.system(size: 23, weight: .bold, design: .rounded))
                Text("Combine a video track and an audio track without re-encoding.")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if let tool = model.ffmpegURL {
                Button { model.chooseTool() } label: {
                    Label("FFmpeg", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.primary, .green)
                }
                .disabled(model.isMerging)
                .help("Change the selected tool (\(tool.path))")
            }
            Button { model.showingHelp = true } label: {
                Label("Help", systemImage: "questionmark.circle")
            }
        }
    }

    private var setup: some View {
        HStack(spacing: 14) {
            Image(systemName: model.ffmpegURL == nil ? "puzzlepiece.extension" : "checkmark.circle")
                .font(.title2).foregroundStyle(model.ffmpegURL == nil ? Color.indigo : .green)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.ffmpegURL == nil ? "FFmpeg required" : "FFmpeg ready")
                    .font(.headline)
                Text(model.ffmpegURL == nil
                     ? "Select a trusted installation for this session. See Help for setup."
                     : "Add both files to preview the tracks and adjust their timing.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.ffmpegURL == nil {
                Button("Choose FFmpeg…") { model.chooseTool() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    private func source(_ slot: FileRole, title: String, url: URL?, symbol: String, tint: Color) -> some View {
        SourceCard(title: title, symbol: symbol, url: url, tint: tint, compact: editing,
                   choose: { model.chooseInput(slot) },
                   clear: { slot == .video ? model.clearVideo() : model.clearAudio() },
                   receive: { receive($0, slot: slot) })
    }

    private func receive(_ providers: [NSItemProvider], slot: FileRole?) -> Bool {
        guard !model.isMerging else { return false }
        Task { model.handleDroppedURLs(await DropReader.urls(from: providers), slot: slot) }
        return true
    }

    private var workspace: some View {
        HStack(spacing: 24) {
            VStack(spacing: 14) {
                PlayerPreviewView(player: model.previewPlayer.avPlayer)
                    .frame(width: 300, height: 169)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack {
                    Button { model.togglePlayback() } label: {
                        Label(model.isPlaying ? "Pause" : "Play",
                              systemImage: model.isPlaying ? "pause.fill" : "play.fill")
                    }
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(model.session == nil)
                    Spacer()
                    Text(String(format: "%.3f s", model.currentDisplayTime))
                        .font(.body.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(width: 300)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Track sync").font(.headline)
                    Spacer()
                    Text(model.overlapLabel).foregroundStyle(.secondary).monospacedDigit()
                }
                if let layout = model.layout, let session = model.session {
                    SyncTimelineView(
                        layout: layout, peaks: session.peaks, thumbnails: session.thumbnails,
                        playheadDisplayTime: model.currentDisplayTime,
                        onDelayChange: { model.setAudioDelay($0, rebuildPlayer: false) },
                        onDelayCommit: { model.commitDelay() },
                        onSeek: { model.seek(toDisplayTime: $0) }
                    )
                    .frame(height: 146)
                    .focusable().focused($timelineFocused)
                    .onAppear { timelineFocused = true }
                    .onKeyPress(.leftArrow) { model.nudgeFrames(-1); return .handled }
                    .onKeyPress(.rightArrow) { model.nudgeFrames(1); return .handled }
                    offsetControls
                } else {
                    VStack(spacing: 12) {
                        if model.isAnalyzing {
                            ProgressView().controlSize(.small)
                            Text("Preparing the waveform and filmstrip…")
                            Button("Skip Preview", action: model.skipPreview)
                        } else {
                            Image(systemName: "film").font(.title2)
                            Text("Preview unavailable").font(.headline)
                            Text("You can try exporting at the original timing.")
                        }
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var offsetControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("Audio offset").fontWeight(.medium)
                Text(SyncLayout.formatSeconds(model.audioDelay))
                    .monospacedDigit().foregroundStyle(.purple)
                Spacer()
                Text("Drag the waveform to shift audio").font(.callout).foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { model.audioDelay },
                                  set: { model.setAudioDelay($0, rebuildPlayer: true) }),
                   in: delayRange)
                .tint(.purple).accessibilityLabel("Audio offset")
            HStack {
                Button("−1 frame") { model.nudgeFrames(-1) }
                Button("−0.1 s") { model.nudge(seconds: -0.1) }
                Spacer()
                Button("Reset", action: model.resetOffset)
                Spacer()
                Button("+0.1 s") { model.nudge(seconds: 0.1) }
                Button("+1 frame") { model.nudgeFrames(1) }
            }
            .controlSize(.small)
        }
    }

    private var delayRange: ClosedRange<Double> {
        guard let session = model.session else { return -2 ... 2 }
        let limit = max(session.videoDuration, session.audioDuration, 1)
        return -limit ... limit
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { model.swap() } label: {
                Label("Swap", systemImage: "arrow.left.arrow.right")
            }
            .disabled(model.isMerging || (model.videoURL == nil && model.audioURL == nil))
            .help("Swap video and audio")
            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).lineLimit(2).help(error)
            } else {
                Text(model.ffmpegURL == nil ? "Export creates a new MP4 file." : model.status)
                    .lineLimit(2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if model.lastOutput != nil {
                Button("Show in Finder", action: model.revealLastOutput)
            }
            if model.isMerging {
                ProgressView().controlSize(.small)
                Button("Cancel", action: model.cancelExport)
            } else {
                Button { Task { await model.merge() } } label: {
                    Label("Export MP4…", systemImage: "square.and.arrow.up")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!model.canMerge)
            }
        }
        .frame(minHeight: 36)
    }
}

private struct SourceCard: View {
    let title: String
    let symbol: String
    let url: URL?
    let tint: Color
    let compact: Bool
    let choose: () -> Void
    let clear: () -> Void
    let receive: ([NSItemProvider]) -> Bool
    @State private var targeted = false

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 10) {
                    icon
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        filename
                    }
                    Spacer(minLength: 0)
                    Button("Change…", action: choose).controlSize(.small)
                    clearButton
                }
            } else {
                VStack(spacing: 14) {
                    icon
                    Text(title).font(.title2.weight(.semibold))
                    if url == nil {
                        Text(title == "Video" ? "Drop a video file here" : "Drop an audio file here")
                            .foregroundStyle(.secondary)
                    } else {
                        HStack { filename; clearButton }
                    }
                    Button(url == nil ? "Choose \(title)…" : "Change \(title)…", action: choose)
                        .controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(compact ? 14 : 20)
        .frame(maxWidth: .infinity)
        .background(tint.opacity(targeted ? 0.15 : 0.055), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(tint.opacity(targeted ? 1 : 0.33),
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: url == nil ? [6, 5] : []))
                .allowsHitTesting(false)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted, perform: receive)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var filename: some View {
        Text(url?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle)
    }

    private var icon: some View {
        Image(systemName: symbol)
            .font(.system(size: compact ? 18 : 30, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: compact ? 36 : 64, height: compact ? 36 : 64)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: compact ? 10 : 20))
            .accessibilityHidden(true)
    }

    private var clearButton: some View {
        Button(action: clear) { Image(systemName: "xmark.circle.fill") }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .accessibilityLabel("Remove \(title.lowercased())")
            .help("Remove \(title.lowercased()) from the project")
    }
}

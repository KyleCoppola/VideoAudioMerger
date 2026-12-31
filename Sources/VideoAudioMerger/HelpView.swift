import SwiftUI

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Video Audio Merger Help").font(.title2.bold())
                Spacer()
                Text("Version \(version)").foregroundStyle(.secondary)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    topic("Choose FFmpeg", "Install a current macOS build separately. If you use Homebrew, run brew install ffmpeg, then which ffmpeg in Terminal. Click Choose FFmpeg and press ⇧⌘G to enter the path. Only select an executable you trust. Choose it again each time you launch.")
                    Link("FFmpeg download options", destination: URL(string: "https://ffmpeg.org/download.html")!)
                    topic("Add the tracks", "Choose or drop one file per card. You can also drop a pair and use Swap if needed. MP4, MOV, M4V, M4A, AAC, self-contained M4S, MKV and WebM are accepted. Only tracks compatible with MP4 can be copied.")
                    topic("Sync the audio", "Click the filmstrip to seek. Drag the waveform to shift audio. A positive offset delays audio. A negative offset delays video. Space toggles playback and the arrow keys nudge one frame when the timeline has focus. Skip preview to export at the original timing.")
                    topic("Export a new file", "Press ⌘Return. The first video and first audio tracks are copied without re-encoding. Export stops at the shorter track, so the preview may show extra material. Check the result before sharing it.")
                    topic("Files and recovery", "Grant access only to the files and destination you choose. Temporary previews need free space. Close the app to clear them. Cancel an export or retry with a fresh filename. A forced quit can leave temporary files. Your originals stay in place.")
                    topic("Privacy and licensing", "The app keeps no recent-file list and sends no analytics. macOS can remember folder choices. Media itself can contain private information. Video Audio Merger uses the MIT license. FFmpeg is separate and has its own license. See LICENSE and EXTERNAL-TOOLS.md in the app’s Resources folder.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 12)
                .textSelection(.enabled)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 548, height: 540)
    }

    private func topic(_ heading: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).font(.headline)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

# Video Audio Merger

**macOS and Windows preview · 1.0.0**

Combine the first video track of one file with the first audio track of another. Check sync against a filmstrip and waveform, then save a new MP4. Export copies the selected streams without re-encoding. Preview files are transcoded separately.

## Choose a build

| Platform | Package | Setup |
| --- | --- | --- |
| Apple Silicon · macOS 14 or later | VideoAudioMerger-1.0.0-macOS-arm64-adhoc.zip | Extract the app. This preview is ad hoc signed without Developer ID or notarization. Gatekeeper can block downloaded copies. |
| Windows x64 · Windows 10 or 11 with .NET Framework 4.8 or later | VideoAudioMerger-1.0.0-Windows-x64.zip | Extract the entire ZIP to a local folder and open VideoAudioMerger.exe. The preview is unsigned. Windows may warn about an unknown publisher. |

Keep system protections enabled. Verify the ZIP against SHA256SUMS before opening it. You can inspect the source and build locally. Continuous playback on Windows uses Windows media features. The **Preview 10 s** button plays a short section from the cursor through FFmpeg even without Windows video codecs. It uses a 15 fps picture to check approximate sync. Export still copies the original streams. Use a full FFmpeg build with libx264, AAC and the waveform and tile filters for preview.

## Get started

1. Install a current FFmpeg build separately from a provider you trust. See the [project download options](https://ffmpeg.org/download.html). On a Mac with [Homebrew](https://formulae.brew.sh/formula/ffmpeg), you can use `brew install ffmpeg`.
2. Open Video Audio Merger and click **Choose FFmpeg**. Select the executable named `ffmpeg` on Mac or `ffmpeg.exe` on Windows. It runs with your account’s permissions. Verify its source first. Choose it again each session.
3. If you need help locating it, use `which ffmpeg` in Terminal on macOS and Shift-Command-G in the picker. On Windows browse to the bin folder of your FFmpeg installation.
4. Use **Choose Video** and **Choose Audio**, or drop a file on each card. Drop both together to match by filename and use **Swap** if they land in the wrong order.
5. Click the filmstrip to seek and use **Play** to check sync. Drag the waveform to move audio. The frame buttons or arrow keys with timeline focus adjust by one nominal frame. Positive offsets delay audio and negative offsets delay video. **Reset** restores zero.
6. Choose **Export MP4** or press Command-Return on Mac or Ctrl-Enter on Windows and give the result a new filename. Use **Show in Finder** or **Show in folder** to reveal the result. Review it before sharing or removing any originals.

## What to expect

- Accepted containers and extensions include MP4, M4V, MOV, M4A, AAC, self-contained M4S, WebM and MKV. Separate DASH fragments without initialization data, playlists, remote URLs and symbolic links to media are unsupported. Pick the real files.
- Selected codecs must be compatible with MP4 stream copy. H.264 video and AAC audio are a good starting point. Existing sound in the video is omitted. Extra streams, subtitles, attachments and chapters are not copied.
- Export uses FFmpeg’s `-shortest` option. With a delay, one track starts later. The preview shows both complete tracks, including any overhang. Packet boundaries and codec priming can affect final timing. There is no automatic time stretching.
- Previews use temporary disk space and can take time for longer media. **Skip Preview** allows an export at the original timing. If preview decoding or encoding fails, compatible tracks may still copy. Update FFmpeg and make sure the files are readable and contain the expected streams.
- Keep free space for the preview and a complete export. Use a writable folder that supports exclusive file renames. If an export fails or a name is taken, retry with another filename. The app stages the output beside its destination and checks for audio and video before saving. It refuses to replace a file.
- **Cancel** stops an active export. Normal quit clears previews. A crash, forced quit or disconnect may leave a temporary preview folder named `videoaudiomerger-…` in the system temporary directory or a hidden `.videoaudiomerger-…` staging folder at the destination. Verify their contents and that the app is closed before removing any leftovers.

## Privacy

Processing happens locally through the external tool you select. The app has no account, analytics, background updater or built-in network service. The optional download link opens in your browser. Avoid sensitive content in synchronized folders if cloud copies are a concern. The OS may remember panel locations. Paths can appear in local process arguments or diagnostics. The app disables automatic copying of ordinary file and stream metadata. Encoded tracks can still contain identifying information. Inspect any output you intend to share.

To uninstall, remove Video Audio Merger.app or the extracted Windows folder. Original files, exports and your FFmpeg installation stay where you put them. If reporting a problem, include versions and reproduction steps with synthetic media. Redact names, paths and diagnostics. Keep sensitive reports off public issue trackers.

## Build and test

### macOS

Use Xcode with Swift 6 or newer and the macOS SDK. No additional Swift packages are required. From the source directory run the following commands.

```sh
swift build -c release --product VideoAudioMerger
swift run VideoAudioMergerCheck
VIDEO_AUDIO_MERGER_FFMPEG="$(command -v ffmpeg)" swift run -c release VideoAudioMergerCheck
bash scripts/package_app.sh
```

The second command runs local checks. The third adds synthetic media integration tests using your installed FFmpeg. The environment variable is only used by the tests. The packaging script uses a fresh build directory, generates the icon, checks linked libraries, signs ad hoc with hardened runtime, verifies the signature and creates a ZIP. It builds for the current architecture. Pass a new output folder as the first argument for repeated builds. The default is `dist`.

### Windows

Use a recent .NET SDK with the .NET Framework 4.8 targeting pack and PowerShell 7. There are no external NuGet package dependencies. The Windows package script runs synthetic integration tests in an interactive Windows session, builds a portable ZIP and checks that the extracted app opens and closes.

```powershell
$env:VIDEO_AUDIO_MERGER_FFMPEG = (Get-Command ffmpeg.exe -CommandType Application).Source
./scripts/package-windows.ps1
```

The GitHub Actions workflow uses a checksum-pinned FFmpeg test executable in runner temporary storage. The app and the release archives never include it. A separate test artifact contains screenshots with synthetic data.

## License

Video Audio Merger is available under the [MIT license](LICENSE) with credit to Video Audio Merger contributors. FFmpeg is installed separately and carries its own terms. See [external tools and rights](EXTERNAL-TOOLS.md).

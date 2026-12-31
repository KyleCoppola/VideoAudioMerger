# External tools and rights

Video Audio Merger 1.0.0 uses the MIT license in LICENSE for its own code, documentation and original icon. That license does not grant rights to FFmpeg, other installed software or your media.

## FFmpeg

Video Audio Merger starts the executable you select as a separate process. The app passes local media paths and options through arguments, reads process diagnostics and uses files for results. The installed apps and local packaging scripts do not download FFmpeg. GitHub Actions temporarily extracts a checksum-pinned FFmpeg executable from the imageio-ffmpeg 0.8.2 Windows wheel for integration testing only. The release contains no FFmpeg executable, source, headers, libraries, codecs or installer. No FFmpeg library is linked into the app.

FFmpeg is developed by the FFmpeg project and its contributors. FFmpeg is generally licensed under LGPL version 2.1 or later. Enabling certain optional components makes the GPL applicable. Other build choices can affect whether a particular binary may be redistributed. Check the exact provider, configuration and notices for the build you use. If you change the packaging to include any third-party components, review those rights and obligations separately before distribution.

- [FFmpeg project and downloads](https://ffmpeg.org/download.html)
- [FFmpeg license and legal considerations](https://ffmpeg.org/legal.html)
- [Homebrew formula and package license](https://formulae.brew.sh/formula/ffmpeg)

## Platform and other materials

The Mac app uses Swift and system frameworks on macOS. The Windows app uses WPF and the installed .NET Framework. System controls and fonts are provided by each platform. Neither build ships an SDK, a separate runtime, third-party package, sample media or font file. The build creates the icon directly from the drawing code in scripts/AppIcon.swift. Tests generate temporary signal and color fixtures locally.

Use media that you have permission to process and share. Copying or merging tracks does not change their ownership.

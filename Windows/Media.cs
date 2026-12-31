using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

[assembly: InternalsVisibleTo("Checks")]

namespace VideoAudioMerger
{
    internal sealed class Preview : IDisposable
    {
        internal readonly string Folder = Path.Combine(Path.GetTempPath(), "VideoAudioMerger-" + Guid.NewGuid().ToString("N"));
        internal string Video => Path.Combine(Folder, "video.mp4");
        internal string Audio => Path.Combine(Folder, "audio.m4a");
        internal string Strip => Path.Combine(Folder, "strip.png");
        internal string Wave => Path.Combine(Folder, "wave.png");
        internal double VideoDuration, AudioDuration, Fps;
        internal double Span(double offset) => Math.Max(VideoDuration, AudioDuration + offset) - Math.Min(0, offset);
        internal double Overlap(double offset) => Math.Max(0, Math.Min(VideoDuration, AudioDuration + offset) - Math.Max(0, offset));

        public void Dispose()
        {
            for (int i = 0; i < 6; ++i)
            {
                try { if (Directory.Exists(Folder)) Directory.Delete(Folder, true); return; }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                Thread.Sleep(50);
            }
        }
    }

    internal sealed class Media
    {
        internal const string Extensions = "*.mp4;*.m4v;*.m4a;*.m4s;*.aac;*.mov;*.mkv;*.webm";
        internal static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
        internal readonly string Tool;
        private static readonly string[] LocalInput = {
            "-protocol_whitelist", "file", "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,aac"
        };
        private static readonly string[] Base = { "-nostdin", "-nostats", "-hide_banner", "-n" };
        internal static string FilePath(string file)
        {
            if (string.IsNullOrEmpty(file) || !Regex.IsMatch(file, @"^[A-Za-z]:[\\/]") ||
                file.IndexOf(':', 2) >= 0 || file.IndexOfAny(Path.GetInvalidPathChars()) >= 0)
                throw new InvalidDataException("Choose a file on a local drive.");
            string path = Path.GetFullPath(file);
            if (new DriveInfo(Path.GetPathRoot(path)).DriveType == DriveType.Network)
                throw new InvalidDataException("Copy this file to a local drive first.");
            return path;
        }

        private static string Readable(string file)
        {
            string path = FilePath(file);
            var info = new FileInfo(path);
            if (!info.Exists || info.Length == 0 || (info.Attributes & FileAttributes.ReparsePoint) != 0)
                throw new InvalidDataException("Choose a nonempty file directly, without a shortcut or link.");
            return path;
        }

        internal static string Input(string file)
        {
            string path = Readable(file);
            if (!Extensions.Split(';').Contains("*" + Path.GetExtension(path), StringComparer.OrdinalIgnoreCase))
                throw new InvalidDataException("Unsupported file type. See Help for accepted files.");
            return path;
        }

        internal Media(string executable)
        {
            Tool = Readable(executable);
            if (!Path.GetFileName(Tool).Equals("ffmpeg.exe", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Select a trusted copy of ffmpeg.exe.");
        }

        // All arguments are separate strings, quoted for the Windows C runtime. No shell is used.
        private static string Quote(string value)
        {
            if (value.Contains("\"") || value.EndsWith("\\", StringComparison.Ordinal))
                throw new InvalidDataException("Invalid argument.");
            return "\"" + value + "\"";
        }

        internal string Run(IEnumerable<string> args, CancellationToken stop, bool probe = false)
        {
            stop.ThrowIfCancellationRequested();
            var start = new ProcessStartInfo(Tool, string.Join(" ", Base.Concat(args).Select(Quote))) {
                WorkingDirectory = Path.GetDirectoryName(Tool), UseShellExecute = false,
                CreateNoWindow = true, RedirectStandardError = true, StandardErrorEncoding = Encoding.UTF8
            };
            start.EnvironmentVariables.Remove("FFREPORT");
            start.EnvironmentVariables["AV_LOG_FORCE_NOCOLOR"] = "1";
            var log = new StringBuilder();
            using var process = new Process { StartInfo = start };
            process.ErrorDataReceived += (_, e) => {
                if (e.Data == null) return;
                log.AppendLine(e.Data);
                if (log.Length > 131072) log.Remove(0, log.Length - 131072);
            };
            process.Start();
            process.BeginErrorReadLine();
            using var cancel = stop.Register(() => {
                try { if (!process.HasExited) process.Kill(); }
                catch (InvalidOperationException) { }
                catch (System.ComponentModel.Win32Exception) { }
            });
            process.WaitForExit();
            stop.ThrowIfCancellationRequested();
            string details = log.ToString();
            if (process.ExitCode != 0 && !probe)
            {
                string message = details.Split(new[] { '\r','\n' }, StringSplitOptions.RemoveEmptyEntries)
                    .LastOrDefault(line => Regex.IsMatch(line, "invalid|error|failed|matches no streams", RegexOptions.IgnoreCase));
                throw new InvalidDataException(message == null ? "FFmpeg could not read or copy the selected tracks." :
                    message.Substring(0, Math.Min(260, message.Length)));
            }
            return details;
        }

        private static void AddInput(List<string> args, string path, bool force)
        {
            args.AddRange(LocalInput);
            if (force && Regex.IsMatch(path, @"\.(mp4|m4a|m4s|m4v|mov)$", RegexOptions.IgnoreCase))
                args.AddRange(new[] { "-f", "mp4" });
            args.AddRange(new[] { "-i", path });
        }

        internal (double seconds, double fps, bool video, bool audio) Probe(string path, CancellationToken token)
        {
            var args = new List<string>();
            AddInput(args, path, false);
            string log = Run(args, token, true);
            Match time = Regex.Match(log, @"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)");
            if (!time.Success) throw new InvalidDataException("Cannot determine the track duration.");
            double seconds = double.Parse(time.Groups[1].Value, Inv)*3600 + double.Parse(time.Groups[2].Value, Inv)*60
                + double.Parse(time.Groups[3].Value, Inv);
            if (seconds <= 0 || seconds > 8640000) throw new InvalidDataException("Unsupported track duration.");
            Match rate = Regex.Match(log, @"(\d+(?:\.\d+)?) fps");
            double fps = rate.Success ? double.Parse(rate.Groups[1].Value, Inv) : 30;
            return (seconds, fps > 0 && fps < 1000 ? fps : 30,
                Regex.IsMatch(log, @"(?m)^\s*Stream #\d+:\d+[^\r\n]*: Video:"),
                Regex.IsMatch(log, @"(?m)^\s*Stream #\d+:\d+[^\r\n]*: Audio:"));
        }

        internal static List<string> MuxArgs(string video, string audio, string staged, double offset, bool force)
        {
            var args = new List<string> { "-xerror", "-abort_on", "empty_output_stream", "-fflags", "+genpts" };
            void Delay() => args.AddRange(new[] { "-itsoffset", Math.Abs(offset).ToString("0.0000", Inv) });
            if (offset < -0.0005) Delay();
            AddInput(args, video, force);
            if (offset > 0.0005) Delay();
            AddInput(args, audio, force);
            args.AddRange(new[] { "-map","0:V:0","-map","1:a:0","-map_metadata","-1","-map_metadata:s","-1",
                "-map_chapters","-1","-c","copy","-avoid_negative_ts","make_zero","-shortest","-movflags","+faststart",staged });
            return args;
        }

        internal void Export(string video, string audio, string output, double offset, CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            video = Input(video); audio = Input(audio); output = FilePath(output);
            if (double.IsInfinity(offset) || double.IsNaN(offset)) throw new InvalidDataException("Invalid offset.");
            if (!Path.GetExtension(output).Equals(".mp4", StringComparison.OrdinalIgnoreCase) ||
                File.Exists(output) || Directory.Exists(output))
                throw new IOException("Choose a new MP4 filename. Existing files are protected.");
            string staging = Path.Combine(Path.GetDirectoryName(output), ".VideoAudioMerger-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(staging);
            try
            {
                string staged = Path.Combine(staging, "export.mp4");
                try { Run(MuxArgs(video, audio, staged, offset, true), token); }
                catch (InvalidDataException)
                {
                    staged = Path.Combine(staging, "retry.mp4");
                    Run(MuxArgs(video, audio, staged, offset, false), token);
                }
                using (var stream = File.OpenRead(staged))
                {
                    byte[] bytes = new byte[12];
                    if (stream.Read(bytes, 0, 12) != 12 || Encoding.ASCII.GetString(bytes, 4, 4) != "ftyp")
                        throw new InvalidDataException("Invalid MP4 header.");
                }
                var check = Probe(staged, token);
                if (!check.video || !check.audio) throw new InvalidDataException("The export must contain both tracks.");
                token.ThrowIfCancellationRequested();
                File.Move(staged, output); // Same volume. Fails if another process has created the destination.
            }
            finally
            {
                try { Directory.Delete(staging, true); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }

        internal Preview Analyze(string video, string audio, CancellationToken token)
        {
            video = Input(video); audio = Input(audio);
            var preview = new Preview();
            Directory.CreateDirectory(preview.Folder);
            void Convert(string source, params string[] options)
            {
                var args = new List<string>();
                AddInput(args, source, false);
                args.AddRange(options);
                Run(args, token);
            }
            try
            {
                Convert(video, "-map","0:V:0","-an","-vf","scale=640:-2","-pix_fmt","yuv420p","-c:v","libx264",
                    "-preset","veryfast","-crf","26","-movflags","+faststart", preview.Video);
                Convert(audio, "-map","0:a:0","-vn","-c:a","aac","-ac","2","-b:a","128k",preview.Audio);
                var info = Probe(preview.Video, token);
                preview.VideoDuration = info.seconds; preview.Fps = info.fps;
                preview.AudioDuration = Probe(preview.Audio, token).seconds;
                string fps = (12 / info.seconds).ToString("0.000000", Inv);
                Convert(preview.Video, "-vf", "fps=" + fps + ",scale=96:54:force_original_aspect_ratio=decrease," +
                    "pad=96:54:(ow-iw)/2:(oh-ih)/2,tile=12x1", "-frames:v", "1", preview.Strip);
                Convert(preview.Audio, "-filter_complex",
                    "aformat=channel_layouts=mono,aeval=abs(val(0)),aresample=2000,showwavespic=s=1200x100:colors=0x8b42cf:scale=sqrt:filter=peak",
                    "-frames:v","1",preview.Wave);
                token.ThrowIfCancellationRequested();
                return preview;
            }
            catch { preview.Dispose(); throw; }
        }
    }
}

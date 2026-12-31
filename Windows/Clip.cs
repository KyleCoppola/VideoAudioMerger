using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Media;
using System.Threading;

namespace VideoAudioMerger
{
    // A bounded preview for Windows editions that lack the usual video playback components.
    // Each clip uses the existing proxies and is removed on pause, seek, cancel or close.
    internal sealed class Clip : IDisposable
    {
        private const int Rate = 15;
        private readonly string directory;
        private readonly string[] frames;
        private readonly SoundPlayer player;
        private readonly Stopwatch watch = new Stopwatch();
        private readonly double videoStart;
        internal readonly double Start, Length;
        internal bool HasAudio => player != null && player.IsLoadCompleted;
        internal double Position => Start + Math.Min(Length, watch.Elapsed.TotalSeconds);
        internal bool Finished => watch.Elapsed.TotalSeconds >= Length;
        internal int FrameIndex => (int)Math.Floor((watch.Elapsed.TotalSeconds - videoStart) * Rate);
        internal string Frame(int i) => i < 0 || i >= frames.Length ? null : frames[i];

        internal Clip(Media engine, Preview source, double offset, double start, CancellationToken token)
        {
            directory = Path.Combine(source.Folder, Guid.NewGuid().ToString("N"));
            Start = start;
            Length = Math.Min(10, source.Span(offset) - start);
            videoStart = Math.Max(0, Math.Max(0, -offset) - start);
            double audioStart = Math.Max(0, Math.Max(0, offset) - start);
            double videoSeek = Math.Max(0, start - Math.Max(0, -offset));
            double audioSeek = Math.Max(0, start - Math.Max(0, offset));
            string Seconds(double time) => time.ToString("0.000000", Media.Inv);
            Directory.CreateDirectory(directory);
            try
            {
                if (videoSeek < source.VideoDuration && videoStart < Length)
                    engine.Run(new[] { "-ss",Seconds(videoSeek),"-protocol_whitelist","file","-i",source.Video,
                        "-t",Seconds(Length-videoStart),"-an","-vf","fps=15,scale=480:-2","-q:v","3",
                        Path.Combine(directory,"frame-%04d.jpg") },token);
                frames = Directory.GetFiles(directory,"frame-*.jpg").OrderBy(p => p,StringComparer.Ordinal).ToArray();
                if (audioSeek < source.AudioDuration && audioStart < Length)
                {
                    string wav = Path.Combine(directory,"audio.wav");
                    string delay = Math.Round(audioStart * 1000).ToString(Media.Inv);
                    engine.Run(new[] { "-ss",Seconds(audioSeek),"-protocol_whitelist","file","-i",source.Audio,
                        "-t",Seconds(Length),"-vn","-af","adelay=" + delay + ":all=1",
                        "-ar","44100","-ac","2","-c:a","pcm_s16le",wav },token);
                    if (new FileInfo(wav).Length > 100)
                    {
                        player = new SoundPlayer(wav);
                        player.Load();
                    }
                }
                if (frames.Length == 0 && player == null) throw new InvalidDataException("Seek to a point within either track.");
                token.ThrowIfCancellationRequested();
            }
            catch { Dispose(); throw; }
        }

        internal void StartPlayback(bool mute)
        {
            if (!mute) player?.Play();
            watch.Restart();
        }

        public void Dispose()
        {
            if (watch.IsRunning) player?.Stop();
            watch.Stop();
            player?.Dispose();
            try { Directory.Delete(directory, true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}

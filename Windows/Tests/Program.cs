using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace VideoAudioMerger
{
    internal static class Program
    {
        static int checks;
        static void Expect(bool condition, string what)
        {
            if (!condition) throw new Exception("Failed: " + what);
            Console.WriteLine("PASS " + what);
            checks++;
        }

        static void Reject(Action operation, string label)
        {
            try { operation(); }
            catch (Exception error) when (error is InvalidDataException || error is IOException || error is OperationCanceledException)
            { Expect(true, label); return; }
            throw new Exception("Did not reject " + label);
        }

        static void Capture(MainWindow window, string folder, string name)
        {
            window.UpdateLayout();
            window.Dispatcher.Invoke(DispatcherPriority.ApplicationIdle, new Action(() => { }));
            var root = (FrameworkElement)window.Content;
            var target = new RenderTargetBitmap((int)root.ActualWidth, (int)root.ActualHeight, 96, 96, PixelFormats.Pbgra32);
            target.Render(root);
            var png = new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(target));
            using var output = File.Create(Path.Combine(folder, name + ".png"));
            png.Save(output);
        }

        static void Core(Media engine, string folder)
        {
            var token = CancellationToken.None;
            string video = Path.Combine(folder, "Sunset • video (1) & demo.mp4");
            string audio = Path.Combine(folder, "Sunset • audio.m4a");
            engine.Run(new[] { "-f","lavfi","-i","testsrc2=s=640x360:d=3:r=30","-c:v","libx264","-preset","veryfast",
                "-metadata","title=PRIVATE_SAMPLE_TAG","-metadata:s:v:0","handler_name=PRIVATE_TRACK_TAG",video }, token);
            engine.Run(new[] { "-f","lavfi","-i","sine=frequency=440:duration=3","-af","volume='0.55+0.4*sin(t*5)':eval=frame",
                "-c:a","aac","-ac","2",audio }, token);
            byte[] v = File.ReadAllBytes(video), a = File.ReadAllBytes(audio);
            Expect(System.Text.Encoding.ASCII.GetString(v).Contains("PRIVATE_SAMPLE_TAG"), "fixture metadata present");
            foreach (double delay in new[] { 0.0, 0.25, -0.32 })
            {
                var args = Media.MuxArgs(video, audio, "test.mp4", delay, true);
                Expect(args.Count(x => x == "-protocol_whitelist") == 2 && args.Contains("copy") && !args.Contains("-y"), "restricted stream copy");
                Expect(delay == 0 ? !args.Contains("-itsoffset") :
                    args.IndexOf("-itsoffset") < args.LastIndexOf("-i") && (args.IndexOf("-itsoffset") < args.IndexOf("-i")) == (delay < 0), "delay applied to correct track");
                string result = Path.Combine(folder, "export-" + delay.ToString("F2", Media.Inv) + ".mp4");
                engine.Export(video, audio, result, delay, token);
                var info = engine.Probe(result, token);
                Expect(info.video && info.audio && info.seconds > 2.5 && info.seconds < 3.5, "two streams with offset " + delay);
                var bytes = File.ReadAllBytes(result);
                var text = System.Text.Encoding.ASCII.GetString(bytes);
                Expect(!text.Contains("PRIVATE_SAMPLE_TAG") && !text.Contains("PRIVATE_TRACK_TAG"), "private tags omitted");
                Reject(() => engine.Export(video, audio, result, 0, token), "no overwrite");
                Expect(File.ReadAllBytes(result).SequenceEqual(bytes), "prior export unchanged");
            }
            string bad = Path.Combine(folder, "bad.mp4");
            File.WriteAllText(bad, "invalid");
            string missing = Path.Combine(folder, "missing.mp4");
            Reject(() => engine.Export(video, audio, video, 0, token), "protect source file");
            Reject(() => engine.Export(video, video, missing, 0, token), "reject missing audio");
            Reject(() => engine.Export(audio, audio, missing, 0, token), "reject missing video");
            Reject(() => engine.Export(bad, audio, missing, 0, token), "bad media");
            Reject(() => engine.Export(video, audio, missing, double.NaN, token), "invalid delay");
            Reject(() => Media.Input("https://example.invalid/video.mp4"), "remote URL");
            Reject(() => Media.Input(video + ":alternate.mp4"), "alternate stream");
            Reject(() => new Media(video), "incorrect tool");
            Expect(!File.Exists(missing) && !Directory.GetDirectories(folder, ".VideoAudioMerger-*").Any(), "no partial output");
            Expect(File.ReadAllBytes(video).SequenceEqual(v) && File.ReadAllBytes(audio).SequenceEqual(a), "unchanged inputs");
            var sw = Stopwatch.StartNew();
            using var stop = new CancellationTokenSource(500);
            Reject(() => engine.Run(new[] { "-re","-f","lavfi","-i","color=d=20:s=64x64","-f","null","-" },stop.Token), "cancel running FFmpeg");
            Expect(stop.IsCancellationRequested && sw.Elapsed.TotalSeconds < 8, "cancellation bounded");
        }

        static async Task CheckWindow(MainWindow window, string folder, string shots, Media engine)
        {
            string audio = Directory.GetFiles(folder, "*audio.m4a").Single();
            string video = Directory.GetFiles(folder, "*demo.mp4").Single();
            Expect(!window.Save.IsEnabled && window.Engine == null, "fresh launch has no saved files or tool");
            Capture(window, shots, "Welcome");
            window.SetTool(engine.Tool);
            await window.AddAsync(new[] { audio, video });
            Expect(window.VideoFile == video && window.AudioFile == audio, "reversed drop pair");
            if (window.Session == null) throw new InvalidDataException("Preview failed. " + window.Status.Text);
            var session = window.Session;
            Expect(window.Strip.Source != null && window.Wave.Source != null && session.Fps == 30, "filmstrip and waveform");
            Expect(session.AudioDuration > 2.5 && session.VideoDuration > 2.5, "playable proxy durations");
            window.Width = window.MinWidth;
            window.Height = window.MinHeight;
            window.Offset.Value = window.Offset.Maximum;
            Expect(!window.Save.IsEnabled, "no overlap disables export");
            window.Offset.Value = 0.35;
            Expect(window.Save.IsEnabled && Math.Abs(session.Overlap(0.35)-2.65) < 0.05, "adjusted overlap");
            Capture(window, shots, "Tracks");
            window.Sound.IsMuted = true;
            window.Play.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await Task.Delay(1100);
            Console.WriteLine("Native media report: video=" + window.HasNativeVideo + ", audio=" + window.HasNativeAudio +
                ", position=" + window.PositionText.Text + ", control=" + window.Play.Content);
            if (window.HasNativeVideo && window.HasNativeAudio && window.Play.Content.ToString() == "Pause")
                window.Play.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            else Console.WriteLine("Continuous playback not confirmed in this environment.");
            window.Offset.Value = 0.2;
            await window.ClipAsync();
            if (window.Sample == null) throw new Exception("Short preview failed. " + window.Status.Text);
            Expect(!window.Play.IsEnabled, "clip prevents simultaneous continuous playback");
            Expect(window.Sample.HasAudio, "FFmpeg clip loads PCM audio");
            await Task.Delay(600);
            Expect(window.LastFrame > 0 && window.Poster.Source != null, "FFmpeg clip displays advancing decoded frames");
            Capture(window, shots, "Playing");
            window.ShortPlay.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Expect(window.Sample == null, "pause and clean clip");
            window.Offset.Value = -0.2;
            string export = Path.Combine(folder, "Sunset.mp4");
            await window.ExportAsync(export);
            Expect(window.Result == export && File.Exists(export), "UI export");
            Capture(window, shots, "Saved");
            await window.ExportAsync(export);
            Expect(window.Result == null && window.Status.Text.Contains("Existing files"), "duplicate error shown");
            window.RemoveAudio.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Expect(window.Session == null && !Directory.Exists(session.Folder), "clearing inputs removes temporary previews");
            var load = window.AddAsync(new[] { audio }, false);
            window.Save.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await load;
            Expect(window.Session == null && window.Save.IsEnabled, "skip preview retains export");
        }

        [STAThread]
        static int Main(string[] args)
        {
            string folder = Path.Combine(Path.GetTempPath(), "Synthetic-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(folder);
            try
            {
                var engine = new Media(Environment.GetEnvironmentVariable("VIDEO_AUDIO_MERGER_FFMPEG"));
                Core(engine, folder);
                var app = new Application();
                var window = new MainWindow();
                bool ok = false;
                window.Loaded += async (_, __) => {
                    try { await CheckWindow(window, folder, args[0], engine); ok = true; }
                    catch (Exception error) { Console.Error.WriteLine(error); }
                    finally { window.Close(); }
                };
                app.Run(window);
                Console.WriteLine("Passed " + checks + " Windows checks");
                return ok ? 0 : 1;
            }
            catch (Exception error) { Console.Error.WriteLine(error); return 1; }
            finally { Directory.Delete(folder, true); }
        }
    }
}

using Microsoft.Win32;
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace VideoAudioMerger
{
    public partial class MainWindow : Window
    {
        [STAThread]
        public static void Main() => new Application().Run(new MainWindow());

        internal string VideoFile, AudioFile, Result;
        internal Media Engine;
        internal Preview Session;
        private CancellationTokenSource current;
        private bool exporting, closing, playing, playbackError, preparingClip;
        internal Clip Sample;
        internal int LastFrame = -1;
        private double position, dragStart, initialDelay, dragSpan;
        private bool dragging;
        private ClockGroup clock;
        private readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(45) };
        private bool Ready => Engine != null && VideoFile != null && AudioFile != null;
        private bool HasOverlap => Session == null || Session.Overlap(Offset.Value) > 0;
        private static Visibility ShowIf(bool condition) => condition ? Visibility.Visible : Visibility.Collapsed;

        public MainWindow()
        {
            InitializeComponent();
            var icon = BitmapDecoder.Create(new Uri("pack://application:,,,/VideoAudioMerger;component/AppIcon.ico"), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
            Logo.Source = icon.Frames.OrderBy(frame => Math.Abs(frame.PixelWidth-64)).First();
            timer.Tick += (_, __) => {
                if (Sample != null)
                {
                    position = Sample.Position;
                    UpdateCursor();
                    int index = Sample.FrameIndex;
                    if (index != LastFrame)
                    {
                        LastFrame = index;
                        string frame = Sample.Frame(index);
                        try { Poster.Source = frame == null ? null : ImageFromFile(frame); }
                        catch (Exception error)
                        {
                            Pause();
                            Notice("Preview stopped. " + error.Message, true);
                            return;
                        }
                    }
                    if (Sample.Finished) Pause();
                    return;
                }
                if (clock == null || !playing) return;
                position = clock.CurrentTime?.TotalSeconds ?? position;
                UpdateCursor();
                if (clock.CurrentState != ClockState.Active) Pause();
                else if (position > Math.Max(0, -Offset.Value) + 1.8 && position < Math.Max(0, -Offset.Value) + Session.VideoDuration && !HasNativeVideo)
                    PlaybackUnavailable();
            };
            Refresh();
        }

        private void Notice(string text, bool warning = false)
        {
            Status.Text = text;
            Status.ToolTip = text;
            Status.Foreground = warning ? Brushes.Firebrick : new SolidColorBrush(Color.FromRgb(69, 80, 111));
        }

        private void Refresh()
        {
            bool idle = current == null;
            bool loaded = Ready;
            CardRow.Height = loaded ? GridLength.Auto : new GridLength(1, GridUnitType.Star);
            WorkRow.Height = loaded ? new GridLength(1, GridUnitType.Star) : GridLength.Auto;
            Setup.Visibility = FilmIcon.Visibility = SoundIcon.Visibility = VideoHint.Visibility = AudioHint.Visibility = ShowIf(!loaded);
            Workspace.Visibility = ShowIf(loaded);
            VideoLabel.Text = VideoFile == null ? "Video" : "Video  ·  " + Path.GetFileName(VideoFile);
            AudioLabel.Text = AudioFile == null ? "Audio" : "Audio  ·  " + Path.GetFileName(AudioFile);
            VideoHint.Text = VideoFile == null ? "Drop a video file here" : "Video selected";
            AudioHint.Text = AudioFile == null ? "Drop an audio file here" : "Audio selected";
            ChooseVideo.Content = VideoFile == null ? "Choose video…" : "Change video…";
            ChooseAudio.Content = AudioFile == null ? "Choose audio…" : "Change audio…";
            RemoveVideo.Visibility = ShowIf(VideoFile != null);
            RemoveAudio.Visibility = ShowIf(AudioFile != null);
            ChangeTool.Visibility = ShowIf(Engine != null);
            ToolButton.Visibility = ShowIf(Engine == null);
            if (Engine != null)
            {
                ToolTitle.Text = "FFmpeg ready";
                ToolHint.Text = "Add both files to preview the tracks and adjust their timing.";
            }
            ChangeTool.IsEnabled = ToolButton.IsEnabled = Cards.IsEnabled = idle;
            Swap.IsEnabled = idle && (VideoFile != null || AudioFile != null);
            Play.IsEnabled = idle && Session != null && !playbackError && Sample == null;
            ShortPlay.IsEnabled = idle && Session != null;
            SyncPanel.IsEnabled = idle && Session != null;
            Save.IsEnabled = !idle || (Ready && HasOverlap);
            Save.Content = idle ? "Export MP4…" : exporting ? "Cancel export" : preparingClip ? "Cancel preview" : "Skip preview";
            Reveal.Visibility = ShowIf(Result != null && idle);
            LayoutTracks();
        }

        private void ChooseTool(object sender, RoutedEventArgs e)
        {
            var dialog = new OpenFileDialog { Filter = "FFmpeg executable|ffmpeg.exe", Title = "Select a trusted ffmpeg.exe" };
            if (dialog.ShowDialog(this) == true) SetTool(dialog.FileName);
        }

        internal void SetTool(string path)
        {
            if (current != null) return;
            try { Engine = new Media(path); _ = ReloadAsync(); }
            catch (Exception error) { Notice(error.Message, true); }
        }

        private void ChooseFile(object sender, RoutedEventArgs e)
        {
            bool video = (string)((Button)sender).Tag == "Video";
            var dialog = new OpenFileDialog { Filter = "Media files|" + Media.Extensions, Title = video ? "Choose video" : "Choose audio" };
            if (dialog.ShowDialog(this) == true) _ = AddAsync(new[] { dialog.FileName }, video);
        }

        private void Clear(object sender, RoutedEventArgs e)
        {
            if ((string)((Button)sender).Tag == "Video") VideoFile = null; else AudioFile = null;
            _ = ReloadAsync();
        }

        private void SwapTracks(object sender, RoutedEventArgs e)
        {
            (VideoFile, AudioFile) = (AudioFile, VideoFile);
            _ = ReloadAsync();
        }

        private void Dragging(object sender, DragEventArgs e)
        {
            e.Effects = current == null && e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        }

        private void Dropped(object sender, DragEventArgs e)
        {
            e.Handled = true;
            if (current != null || !(e.Data.GetData(DataFormats.FileDrop) is string[] files)) return;
            string tag = (sender as Border)?.Tag as string;
            _ = AddAsync(files, tag == null ? (bool?)null : tag == "Video");
        }

        internal async Task AddAsync(string[] files, bool? videoSlot = null)
        {
            if (current != null) return;
            try
            {
                if (files.Length < 1 || files.Length > 2) throw new InvalidDataException("Drop one or two media files.");
                var paths = files.Select(Media.Input).ToArray();
                int Role(string file)
                {
                    string name = Path.GetFileName(file).ToLowerInvariant();
                    if (name.EndsWith(".m4a") || name.EndsWith(".aac") || name.Contains("audio") || name.Contains("sound")) return -1;
                    return name.Contains("video") || name.Contains("visual") ? 1 : 0;
                }
                if (paths.Length == 2)
                {
                    int index = Role(paths[0]) < Role(paths[1]) ? 1 : 0;
                    VideoFile = paths[index]; AudioFile = paths[1-index];
                }
                else if (videoSlot ?? (Role(paths[0]) == 1 || (Role(paths[0]) == 0 && VideoFile == null))) VideoFile = paths[0];
                else AudioFile = paths[0];
                await ReloadAsync();
            }
            catch (Exception error) { Notice(error.Message, true); }
        }

        private static BitmapImage ImageFromFile(string path)
        {
            using var stream = File.OpenRead(path);
            var bitmap = new BitmapImage();
            bitmap.BeginInit();
            bitmap.CacheOption = BitmapCacheOption.OnLoad;
            bitmap.StreamSource = stream;
            bitmap.EndInit();
            bitmap.Freeze();
            return bitmap;
        }

        private void ResetSession()
        {
            StopClock();
            Movie.Close(); Sound.Close();
            Strip.Source = Wave.Source = Poster.Source = null;
            Poster.Visibility = Visibility.Visible;
            Session?.Dispose();
            Session = null; Result = null; playbackError = false;
            Offset.Value = 0;
            position = 0;
            PositionText.Text = "0.000 s";
            OffsetText.Text = "0.000 s";
            OverlapText.Text = "";
            Canvas.SetLeft(Head, 0);
        }

        private void EndTask()
        {
            current.Dispose();
            current = null;
            exporting = false;
            preparingClip = false;
            Refresh();
            if (closing) Close();
        }

        private async Task ReloadAsync()
        {
            ResetSession();
            if (!Ready)
            {
                Refresh();
                Notice(Engine == null ? "Choose FFmpeg to enable preview and export." : "Choose a video and an audio track.");
                return;
            }
            current = new CancellationTokenSource();
            var token = current.Token;
            Refresh();
            Notice("Preparing a preview, waveform and filmstrip…");
            try
            {
                Session = await Task.Run(() => Engine.Analyze(VideoFile, AudioFile, token));
                token.ThrowIfCancellationRequested();
                var strip = ImageFromFile(Session.Strip);
                Strip.Source = strip;
                Wave.Source = ImageFromFile(Session.Wave);
                Poster.Source = new CroppedBitmap(strip, new Int32Rect(0, 0, strip.PixelWidth/12, strip.PixelHeight));
                Offset.Maximum = Math.Max(1, Math.Max(Session.VideoDuration, Session.AudioDuration));
                Offset.Minimum = -Offset.Maximum;
                Notice("Ready to export. Click the filmstrip to seek.");
            }
            catch (OperationCanceledException)
            {
                ResetSession();
                Notice("Preview skipped. Export will use the original timing.");
            }
            catch (Exception error)
            {
                ResetSession();
                Notice("Preview unavailable. You can try exporting at the original timing. " + error.Message, true);
            }
            finally { EndTask(); }
        }

        private void SaveAs(object sender, RoutedEventArgs e)
        {
            if (current != null) { current.Cancel(); return; }
            if (!Ready || !HasOverlap) return;
            Pause();
            var dialog = new SaveFileDialog {
                Title = "Export to a new MP4 file", AddExtension = true, DefaultExt = ".mp4", Filter = "MP4 video|*.mp4",
                InitialDirectory = Path.GetDirectoryName(VideoFile), OverwritePrompt = false,
                FileName = Path.GetFileNameWithoutExtension(VideoFile) + "_merged.mp4"
            };
            if (dialog.ShowDialog(this) == true) _ = ExportAsync(dialog.FileName);
        }

        internal async Task ExportAsync(string destination)
        {
            if (current != null || !Ready || !HasOverlap) return;
            Pause();
            double delay = Offset.Value;
            Result = null;
            exporting = true;
            current = new CancellationTokenSource();
            var token = current.Token;
            Refresh();
            Notice("Copying and checking the selected tracks…");
            try
            {
                await Task.Run(() => Engine.Export(VideoFile, AudioFile, destination, delay, token));
                Result = destination;
                Notice("Saved " + Path.GetFileName(destination));
            }
            catch (OperationCanceledException) { Notice("Export canceled."); }
            catch (Exception error) { Notice(error.Message, true); }
            finally { EndTask(); }
        }

        private void ShowResult(object sender, RoutedEventArgs e)
        {
            try { if (Result != null) Process.Start("explorer.exe", "/select,\"" + Result + "\""); }
            catch (Exception error) { Notice(error.Message, true); }
        }

        private void OffsetChanged(object sender, RoutedPropertyChangedEventArgs<double> e)
        {
            if (Session == null) return;
            StopClock();
            Result = null;
            Reveal.Visibility = Visibility.Collapsed;
            Save.IsEnabled = HasOverlap;
            Notice(HasOverlap ? "Ready to export." : "Adjust the offset until both tracks overlap.", !HasOverlap);
            LayoutTracks();
        }

        private void Nudge(object sender, RoutedEventArgs e)
        {
            if (Session == null) return;
            string value = (string)((Button)sender).Tag;
            if (value == "0") Offset.Value = 0;
            else if (value.EndsWith("f")) Offset.Value += (value.StartsWith("-") ? -1 : 1) / Session.Fps;
            else Offset.Value += double.Parse(value, Media.Inv);
        }

        private void TimelineSize(object sender, SizeChangedEventArgs e) => LayoutTracks();

        private void LayoutTracks()
        {
            if (Session == null) return;
            double delay = Offset.Value;
            double width = Timeline.ActualWidth / Session.Span(delay);
            Strip.Width = Session.VideoDuration * width;
            Wave.Width = Session.AudioDuration * width;
            Canvas.SetLeft(Strip, Math.Max(0, -delay) * width);
            Canvas.SetLeft(Wave, Math.Max(0, delay) * width);
            OffsetText.Text = delay.ToString("+0.000;-0.000;0.000", Media.Inv) + " s";
            OverlapText.Text = "Overlap  " + Session.Overlap(delay).ToString("0.000", Media.Inv) + " s";
            position = Math.Min(position, Session.Span(delay));
            UpdateCursor();
        }

        private void UpdateCursor()
        {
            if (Session == null) return;
            Canvas.SetLeft(Head, position * Timeline.ActualWidth / Session.Span(Offset.Value));
            PositionText.Text = (position + Math.Min(0, Offset.Value)).ToString("0.000", Media.Inv) + " s";
        }

        private void TrackDown(object sender, MouseButtonEventArgs e)
        {
            if (Session == null || Timeline.ActualWidth == 0) return;
            var point = e.GetPosition(Tracks);
            if (Sample != null) Pause();
            if (point.Y < 62)
            {
                position = Session.Span(Offset.Value) * point.X / Timeline.ActualWidth;
                UpdateCursor();
                Seek();
                if (clock == null && Strip.Source is BitmapSource image)
                {
                    int index = Math.Max(0, Math.Min(11, (int)(12 * (position - Math.Max(0, -Offset.Value)) / Session.VideoDuration)));
                    Poster.Source = new CroppedBitmap(image, new Int32Rect(index * image.PixelWidth/12, 0, image.PixelWidth/12, image.PixelHeight));
                }
            }
            else
            {
                dragStart = point.X; initialDelay = Offset.Value; dragSpan = Session.Span(initialDelay);
                dragging = Tracks.CaptureMouse();
            }
        }

        private void TrackMove(object sender, MouseEventArgs e)
        {
            if (dragging && Timeline.ActualWidth > 0)
                Offset.Value = initialDelay + (e.GetPosition(Tracks).X - dragStart) * dragSpan / Timeline.ActualWidth;
        }
        private void TrackUp(object sender, MouseButtonEventArgs e) => Tracks.ReleaseMouseCapture();
        private void TrackLost(object sender, MouseEventArgs e) => dragging = false;

        private void Seek() => clock?.Controller.SeekAlignedToLastTick(TimeSpan.FromSeconds(position), TimeSeekOrigin.BeginTime);

        private void Pause()
        {
            timer.Stop();
            if (Sample != null)
            {
                Sample.Dispose();
                Sample = null;
                ShortPlay.Content = "Preview 10 s";
                Play.IsEnabled = current == null && Session != null && !playbackError;
                Notice("Short preview stopped. Use the filmstrip to seek.");
            }
            clock?.Controller.Pause();
            playing = false;
            Play.Content = "Play";
        }

        private void StopClock()
        {
            Pause();
            if (clock == null) return;
            var previous = clock;
            clock = null;
            previous.Controller.Remove();
            Movie.Clock = null;
            Sound.Clock = null;
            Poster.Visibility = Visibility.Visible;
        }

        private void FailedPlayback(object sender, ExceptionRoutedEventArgs e)
        {
            e.Handled = true;
            if (clock != null) PlaybackUnavailable();
        }

        internal bool HasNativeVideo => Movie.NaturalVideoWidth > 0 && Movie.HasVideo;
        internal bool HasNativeAudio => Sound.HasAudio;

        private void PlaybackUnavailable()
        {
            StopClock();
            playbackError = true;
            Play.IsEnabled = false;
            Notice("Continuous playback unavailable. Use Preview 10 s to check timing with FFmpeg.", true);
        }

        private void PreviewClip(object sender, RoutedEventArgs e)
        {
            if (Sample != null) Pause();
            else _ = ClipAsync();
        }

        internal async Task ClipAsync()
        {
            if (current != null || Session == null) return;
            StopClock();
            double delay = Offset.Value;
            if (position >= Session.Span(delay) - 0.04) position = 0;
            double from = position;
            current = new CancellationTokenSource();
            var token = current.Token;
            preparingClip = true;
            Notice("Preparing a short sync preview…");
            Refresh();
            try
            {
                Sample = await Task.Run(() => new Clip(Engine, Session, delay, from, token));
                token.ThrowIfCancellationRequested();
                LastFrame = int.MinValue;
                Poster.Visibility = Visibility.Visible;
                Sample.StartPlayback(Sound.IsMuted);
                ShortPlay.Content = "Pause clip";
                timer.Start();
                Notice("Previewing up to 10 seconds from the cursor.");
            }
            catch (OperationCanceledException) { Pause(); Notice("Preview canceled."); }
            catch (Exception error) { Pause(); Notice(error.Message, true); }
            finally { EndTask(); }
        }

        private void TogglePlay(object sender, RoutedEventArgs e)
        {
            if (Sample != null) { Pause(); return; }
            if (!Play.IsEnabled || Session == null) return;
            if (playing) { Pause(); return; }
            try
            {
                double offset = Offset.Value;
                if (position >= Session.Span(offset) - 0.04) position = 0;
                if (clock == null)
                {
                    var group = new ParallelTimeline { Duration = TimeSpan.FromSeconds(Session.Span(offset)) };
                    group.Children.Add(new MediaTimeline(new Uri(Session.Video)) {
                        BeginTime = TimeSpan.FromSeconds(Math.Max(0, -offset)), Duration = TimeSpan.FromSeconds(Session.VideoDuration)
                    });
                    group.Children.Add(new MediaTimeline(new Uri(Session.Audio)) {
                        BeginTime = TimeSpan.FromSeconds(Math.Max(0, offset)), Duration = TimeSpan.FromSeconds(Session.AudioDuration)
                    });
                    clock = (ClockGroup)group.CreateClock(true);
                    Movie.Clock = (MediaClock)clock.Children[0];
                    Sound.Clock = (MediaClock)clock.Children[1];
                    clock.Controller.Begin();
                    Poster.Visibility = Visibility.Collapsed;
                }
                Seek();
                clock.Controller.Resume();
                playing = true;
                Play.Content = "Pause";
                timer.Start();
            }
            catch (Exception) { PlaybackUnavailable(); }
        }

        private void Keys(object sender, KeyEventArgs e)
        {
            if (e.Key == Key.F1) { Help(sender, e); e.Handled = true; }
            if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control && Save.IsEnabled && current == null)
            { SaveAs(sender, e); e.Handled = true; }
            if (current != null || Session == null || Keyboard.Modifiers != ModifierKeys.None) return;
            if (e.Key == Key.Space && !(e.OriginalSource is Button))
            { TogglePlay(sender, e); e.Handled = true; }
            if (e.Key == Key.Left || e.Key == Key.Right)
            { Offset.Value += (e.Key == Key.Left ? -1 : 1) / Session.Fps; e.Handled = true; }
        }

        private void ClosingWindow(object sender, CancelEventArgs e)
        {
            if (current != null) { closing = true; e.Cancel = true; current.Cancel(); }
            else ResetSession();
        }

        private void Help(object sender, RoutedEventArgs e)
        {
            MessageBox.Show(this,
                "1. Install FFmpeg separately. Select a trusted ffmpeg.exe each session. See ffmpeg.org/download.html.\n\n" +
                "2. Choose or drop a video and an audio file. MP4, M4A, MOV, M4V, AAC, self-contained M4S, MKV and WebM are supported inputs.\n\n" +
                "3. Click the filmstrip to seek. Drag the waveform to shift audio. Positive delays audio. Negative delays video. Arrow keys nudge one frame. Play uses Windows media components. Preview 10 s uses FFmpeg to check a short section without Windows video codecs. Install a build with libx264 and AAC.\n\n" +
                "4. Ctrl+Enter exports to a new MP4. Tracks must support stream copy. Export stops at the shorter track. Review the result before sharing.\n\n" +
                "Preview uses temporary disk space. Skip Preview keeps original timing. Cancel stops export. A forced exit can leave temporary files. Keep the originals. No telemetry.\n\n" +
                "MIT · Video Audio Merger contributors. FFmpeg has separate terms. See LICENSE and EXTERNAL-TOOLS.md.",
                "Video Audio Merger 1.0.0 · Help", MessageBoxButton.OK, MessageBoxImage.Information);
        }
    }
}

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Mukker.App.Interop;
using Mukker.Core.Capture;

namespace Mukker.App.Capture;

/// <summary>Stitches newly exposed rows from a series of settled scroll positions.</summary>
internal static class ScrollingCapture
{
    private static readonly TimeSpan SettleTimeout = TimeSpan.FromMilliseconds(900);
    private static readonly TimeSpan SettlePoll = TimeSpan.FromMilliseconds(35);

    public static async Task<BitmapSource> Run(Int32Rect region, Grab first, int heightLimit, double speed)
    {
        using var progress = new ScrollingCaptureProgress();
        progress.Update(first.Height, heightLimit);
        progress.ShowFor(region);
        var strips = new List<byte[]> { first.Pixels };
        var height = await CollectStrips(region, first, heightLimit, speed, progress, strips);
        if (strips.Count == 1) return first.ToBitmap();

        progress.Finishing(height);
        return await Task.Run(() =>
        {
            var result = new WriteableBitmap(first.Width, height, 96, 96, PixelFormats.Bgra32, null);
            var top = 0;
            foreach (var strip in strips)
            {
                var rows = strip.Length / first.Stride;
                result.WritePixels(new Int32Rect(0, 0, first.Width, rows), strip, first.Stride, 0, top);
                top += rows;
            }
            result.Freeze();
            return result;
        });
    }

    private static async Task<int> CollectStrips(Int32Rect region, Grab first, int heightLimit, double speed,
        ScrollingCaptureProgress progress, List<byte[]> strips)
    {
        // The first strip came from the frozen selection. Let those windows
        // disappear before reading any live pixels from the same region.
        await Task.Delay(150);
        if (progress.FinishRequested) return first.Height;

        var hadCursor = Native.GetCursorPos(out var savedCursor);
        var x = region.X + region.Width / 2;
        var y = region.Y + region.Height / 2;
        if (!Native.SetCursorPos(x, y)) return first.Height;

        bool CursorIsOverTarget() => Native.GetCursorPos(out var cursor) &&
            Math.Abs(cursor.X - x) <= 2 && Math.Abs(cursor.Y - y) <= 2;
        bool ShouldFinish() => progress.FinishRequested || !CursorIsOverTarget();

        var delay = TimeSpan.FromSeconds(0.30 - 0.22 * (double.IsFinite(speed) ? Math.Clamp(speed, 0, 1) : 0.6));
        var height = first.Height;
        try
        {
            // Each grab overwrites the same managed buffer and GDI surface. Only
            // the signatures and compact strips we commit outlive a capture step.
            // The page can change while the selection overlay is up. Use the
            // same capped live pixels for the output and the first comparison.
            var bounds = new Int32Rect(region.X, region.Y, region.Width, first.Height);
            using var capturer = new ScreenGrabber.RegionCapturer(bounds);
            var baseline = await GrabSettled(capturer, ShouldFinish);
            if (baseline is not { } settled) return first.Height;
            Buffer.BlockCopy(settled.Frame.Pixels, 0, first.Pixels, 0, first.Pixels.Length);
            var stitchedSig = settled.Signatures;
            var notches = 2;
            var stalls = 0;

            for (var i = 0; i < 400 && height < heightLimit && !ShouldFinish(); i++)
            {
                Native.SendWheel(-notches);
                await Task.Delay(delay);
                var next = await GrabSettled(capturer, ShouldFinish);
                if (next is not { } moved) break;
                var advance = await Task.Run(() => ImageStitcher.FindAdvance(stitchedSig, moved.Signatures));
                if (ShouldFinish()) break;

                var steppedBack = advance is null;
                if (steppedBack)
                {
                    // Recover from an overshoot against the last committed frame.
                    Native.SendWheel(notches);
                    await Task.Delay(delay);
                    notches = Math.Max(1, notches / 2);
                    var back = await GrabSettled(capturer, ShouldFinish);
                    if (back is not { } recovered) break;
                    moved = recovered;
                    advance = await Task.Run(() => ImageStitcher.FindAdvance(stitchedSig, moved.Signatures));
                    if (ShouldFinish()) break;
                    if (advance is null)
                    {
                        AppHost.Log("scrolling capture: lost the overlap after stepping back, stopping");
                        break;
                    }
                }

                if (advance is not int distance) break;
                if (distance > 1)
                {
                    var rows = ImageStitcher.RowsToAppend(distance, height, heightLimit);
                    var strip = new byte[rows * first.Stride];
                    Buffer.BlockCopy(moved.Frame.Pixels, (moved.Frame.Height - distance) * first.Stride,
                        strip, 0, strip.Length);
                    strips.Add(strip);
                    height += rows;
                    stitchedSig = moved.Signatures;
                    progress.Update(height, heightLimit);
                }

                if (steppedBack)
                {
                    if (notches == 1 && i > 3 && ++stalls >= 3) break;
                }
                else if (distance <= 1)
                {
                    if (++stalls >= 2) break;
                }
                else
                {
                    stalls = 0;
                    // Aim for steps of ~60% of the region so the next frame still overlaps.
                    var perNotch = (double)distance / notches;
                    notches = Math.Clamp((int)(region.Height * 0.6 / Math.Max(1, perNotch)), 1, 20);
                }
            }
        }
        finally
        {
            if (hadCursor && CursorIsOverTarget()) Native.SetCursorPos(savedCursor.X, savedCursor.Y);
        }
        return height;
    }

    /// <summary>Waits for consecutive matching grabs or the settle deadline.</summary>
    private static async Task<(Grab Frame, byte[][] Signatures)?> GrabSettled(
        ScreenGrabber.RegionCapturer capturer, Func<bool> shouldFinish)
    {
        byte[][]? previous = null;
        var timer = Stopwatch.StartNew();
        while (!shouldFinish())
        {
            var frame = capturer.Capture();
            var signatures = await Task.Run(() => Signatures(frame));
            if (previous != null)
            {
                var settled = await Task.Run(() => ImageStitcher.FindAdvance(previous, signatures) == 0);
                if (settled || timer.Elapsed >= SettleTimeout)
                    return shouldFinish() ? null : (frame, signatures);
            }
            previous = signatures;
            await Task.Delay(SettlePoll);
        }
        return null;
    }

    private static byte[][] Signatures(Grab frame) =>
        ImageStitcher.RowSignatures(frame.Pixels, frame.Width, frame.Height, frame.Stride);
}

/// <summary>A non-activating status window positioned outside the live capture where possible.</summary>
internal sealed class ScrollingCaptureProgress : Window, IDisposable
{
    private const int DipWidth = 300, DipHeight = 36, DipMargin = 8;
    private const int Escape = 0x1B, FinishHotkey = 1;
    private const uint ExcludeFromCapture = 0x11;
    private readonly TextBlock _label = new()
    {
        Foreground = Brushes.White,
        HorizontalAlignment = HorizontalAlignment.Center,
        VerticalAlignment = VerticalAlignment.Center,
        FontSize = 12,
    };
    private HwndSource? _source;
    private bool _registered, _finishRequested;

    public ScrollingCaptureProgress()
    {
        Title = "Scrolling capture";
        Width = DipWidth;
        Height = DipHeight;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        ShowActivated = false;
        Focusable = false;
        Topmost = true;
        Background = new SolidColorBrush(Color.FromRgb(32, 32, 34));
        Content = _label;
    }

    public bool FinishRequested => _finishRequested || (!_registered && (Native.GetAsyncKeyState(Escape) & 0x8000) != 0);

    public void ShowFor(Int32Rect region)
    {
        var handle = new WindowInteropHelper(this).EnsureHandle();
        var style = Native.GetWindowLong(handle, Native.GWL_EXSTYLE);
        Native.SetWindowLong(handle, Native.GWL_EXSTYLE, style | Native.WS_EX_NOACTIVATE | Native.WS_EX_TOOLWINDOW);
        _source = HwndSource.FromHwnd(handle);
        _source?.AddHook(MessageHook);
        _registered = _source != null && Native.RegisterHotKey(handle, FinishHotkey, Native.MOD_NOREPEAT, Escape);

        var selection = new Rect(region.X, region.Y, region.Width, region.Height);
        Rect? overlapping = null;
        foreach (var monitor in ScreenGrabber.Monitors())
        {
            var bounds = monitor.Bounds;
            var width = Math.Round(DipWidth * monitor.Scale);
            var height = Math.Round(DipHeight * monitor.Scale);
            var margin = Math.Round(DipMargin * monitor.Scale);
            var left = bounds.X + margin;
            var right = bounds.X + bounds.Width - width - margin;
            var top = bounds.Y + margin;
            var bottom = bounds.Y + bounds.Height - height - margin;
            foreach (var candidate in new[]
            {
                new Rect(left, top, width, height), new Rect(right, top, width, height),
                new Rect(left, bottom, width, height), new Rect(right, bottom, width, height)
            })
            {
                // Allow space for the desktop compositor's window border.
                var padded = candidate;
                padded.Inflate(margin, margin);
                if (!padded.IntersectsWith(selection))
                {
                    Place(handle, candidate);
                    return;
                }
                overlapping ??= candidate;
            }
        }

        if (overlapping is { } fallback && SetWindowDisplayAffinity(handle, ExcludeFromCapture))
            Place(handle, fallback);
    }

    public void Update(int height, int limit) => _label.Text = $"{height:N0} / {limit:N0} px  •  Esc to finish";
    public void Finishing(int height) => _label.Text = $"Stitching {height:N0} px…";

    private void Place(IntPtr handle, Rect rect)
    {
        Native.SetWindowPos(handle, Native.HWND_TOPMOST, (int)rect.X, (int)rect.Y, (int)rect.Width, (int)rect.Height,
            Native.SWP_NOACTIVATE);
        Show();
        Native.SetWindowPos(handle, Native.HWND_TOPMOST, (int)rect.X, (int)rect.Y, (int)rect.Width, (int)rect.Height,
            Native.SWP_NOACTIVATE);
    }

    private IntPtr MessageHook(IntPtr handle, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message == Native.WM_HOTKEY && wParam.ToInt32() == FinishHotkey)
        {
            _finishRequested = true;
            handled = true;
        }
        return IntPtr.Zero;
    }

    public void Dispose()
    {
        if (_source != null)
        {
            if (_registered) Native.UnregisterHotKey(_source.Handle, FinishHotkey);
            _source.RemoveHook(MessageHook);
        }
        Close();
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowDisplayAffinity(IntPtr handle, uint affinity);
}

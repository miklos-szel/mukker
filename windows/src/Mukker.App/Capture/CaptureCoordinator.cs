using System;
using System.IO;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Mukker.App.Clipboard;
using Mukker.App.Editor;
using Mukker.App.Interop;
using Mukker.Core.Capture;
using Mukker.Core.Settings;

namespace Mukker.App.Capture;

/// <summary>A capture, plus the display scale it was taken at (for "downscale to 100%").</summary>
internal sealed record CaptureResult(BitmapSource Image, double Scale);

/// <summary>
/// Hotkey/menu → grab the screen → (select) → route by "after capture": open the editor, copy, or save.
/// Captures are stateless: they live only until copied or saved.
/// </summary>
internal sealed class CaptureCoordinator
{
    private readonly AppHost _host;
    private bool _busy;

    public CaptureCoordinator(AppHost host) => _host = host;

    private CaptureSettings Settings => _host.Settings.Current.Capture;

    public async void CaptureArea()
    {
        if (_busy) return;
        _busy = true;
        try
        {
            var vs = ScreenGrabber.VirtualScreen();
            var frozen = ScreenGrabber.Capture(vs);
            var rect = await SelectionSession.Select(frozen, Settings.ShowMagnifierDuringCapture);
            if (rect is not { } r) return;
            var crop = frozen.Crop(new Int32Rect(r.X - vs.X, r.Y - vs.Y, r.Width, r.Height));
            Handle(new CaptureResult(crop.ToBitmap(), ScaleAt(r)));
        }
        catch (Exception e) { AppHost.Log($"capture area failed: {e.Message}"); }
        finally { _busy = false; }
    }

    public void CaptureFullscreen()
    {
        if (_busy) return;
        try
        {
            var m = ScreenGrabber.MonitorUnderCursor();
            Handle(new CaptureResult(ScreenGrabber.Capture(m.Bounds).ToBitmap(), m.Scale));
        }
        catch (Exception e) { AppHost.Log($"capture fullscreen failed: {e.Message}"); }
    }

    public async void CaptureScrolling()
    {
        if (_busy) return;
        _busy = true;
        try
        {
            var previousWindow = Native.GetForegroundWindow();
            var selection = await SelectScrollingRegion();
            if (selection is not { } selected) return;
            if (Native.IsWindow(previousWindow) && !Native.IsIconic(previousWindow) &&
                Native.ProcessIdOf(previousWindow) != Environment.ProcessId)
                Native.SetForegroundWindow(previousWindow);

            var image = await ScrollingCapture.Run(selected.Region, selected.First, selected.HeightLimit, Settings.ScrollSpeed);
            Handle(new CaptureResult(image, ScaleAt(selected.Region)));
        }
        catch (Exception e) { AppHost.Log($"scrolling capture failed: {e.Message}"); }
        finally { _busy = false; }
    }

    private async Task<(Int32Rect Region, Grab First, int HeightLimit)?> SelectScrollingRegion()
    {
        var virtualScreen = ScreenGrabber.VirtualScreen();
        var frozen = ScreenGrabber.Capture(virtualScreen);
        var rect = await SelectionSession.Select(frozen, loupe: false, minSize: 9);
        if (rect is not { } region) return null;

        var heightLimit = ImageStitcher.HeightLimit(region.Width, Settings.ScrollMaxHeight);
        var firstHeight = ImageStitcher.RowsToAppend(region.Height, 0, heightLimit);
        if (firstHeight == 0) return null;
        var first = frozen.Crop(new Int32Rect(region.X - virtualScreen.X, region.Y - virtualScreen.Y, region.Width, firstHeight));
        return (region, first, heightLimit);
    }

    private static double ScaleAt(Int32Rect r)
    {
        foreach (var m in ScreenGrabber.Monitors())
            if (r.X >= m.Bounds.X && r.X < m.Bounds.X + m.Bounds.Width && r.Y >= m.Bounds.Y && r.Y < m.Bounds.Y + m.Bounds.Height)
                return m.Scale;
        return 1;
    }

    private void Handle(CaptureResult capture)
    {
        switch (Settings.AfterCapture)
        {
            case AfterCapture.Copy:
                ImageOutput.Copy(ImageOutput.Prepare(capture.Image, capture.Scale, Settings));
                break;
            case AfterCapture.Save:
                var saved = ImageOutput.Save(ImageOutput.Prepare(capture.Image, capture.Scale, Settings), Settings);
                if (saved.Error != null)
                {
                    // Don't drop the failure: open the capture so nothing is lost, and say why.
                    var w = EditorWindow.Open(_host, capture);
                    MessageBox.Show(w, $"The capture could not be saved: {saved.Error}", "Mukker", MessageBoxButton.OK, MessageBoxImage.Warning);
                }
                break;
            default:
                EditorWindow.Open(_host, capture);
                break;
        }
    }
}

internal static class ImageOutput
{
    /// <summary>Applies the optional "downscale to 100% scale".</summary>
    public static BitmapSource Prepare(BitmapSource image, double scale, CaptureSettings s)
    {
        if (!s.DownscaleToStandard || scale <= 1.01) return image;
        var t = new TransformedBitmap(image, new ScaleTransform(1 / scale, 1 / scale));
        t.Freeze();
        return t;
    }

    public static byte[] Encode(BitmapSource image, SaveFormat format)
    {
        BitmapEncoder enc = format == SaveFormat.Jpeg ? new JpegBitmapEncoder { QualityLevel = 90 } : new PngBitmapEncoder();
        BitmapSource src = image;
        if (format == SaveFormat.Jpeg)
        {
            // JPEG has no alpha: flatten onto white.
            var fmt = new FormatConvertedBitmap(image, PixelFormats.Bgr32, null, 0);
            src = fmt;
        }
        enc.Frames.Add(BitmapFrame.Create(src));
        using var ms = new MemoryStream();
        enc.Save(ms);
        return ms.ToArray();
    }

    /// <summary>PNG + DIB on the clipboard. The monitor records it like any copy, so captures land in history.</summary>
    public static bool Copy(BitmapSource image)
    {
        var data = new DataObject();
        data.SetImage(image);
        data.SetData("PNG", new MemoryStream(Encode(image, SaveFormat.Png)));
        return Paster.SetClipboard(data);
    }

    /// <summary>Saves silently into the configured folder; never overwrites (" 2", " 3", … on collisions).</summary>
    public static (string? Path, string? Error) Save(BitmapSource image, CaptureSettings s)
    {
        try
        {
            var dir = string.IsNullOrWhiteSpace(s.SaveDirectory) ? Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory) : s.SaveDirectory!;
            Directory.CreateDirectory(dir);
            var ext = s.SaveFormat == SaveFormat.Jpeg ? "jpg" : "png";
            var path = ExportNaming.UniquePath(dir, DateTime.Now, ext);
            using var fs = new FileStream(path, FileMode.CreateNew, FileAccess.Write);
            var bytes = Encode(image, s.SaveFormat);
            fs.Write(bytes, 0, bytes.Length);
            return (path, null);
        }
        catch (Exception e) { return (null, e.Message); }
    }
}

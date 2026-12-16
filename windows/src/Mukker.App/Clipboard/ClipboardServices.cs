using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Mukker.App.Interop;
using Mukker.Core;
using Mukker.Core.Clipboard;
using Mukker.Core.Settings;
using Mukker.Core.Storage;

namespace Mukker.App.Clipboard;

/// <summary>Raw clipboard contents read in one OpenClipboard session.</summary>
internal sealed class RawClipboard
{
    public HashSet<string> Formats { get; } = new();
    public List<string>? Files;
    public byte[]? Png;
    public byte[]? Dib;
    public string? Text;
    public byte[]? Rtf;
    public byte[]? Html;
    public string? ChromiumSourceUrl;
    public int? CanIncludeInHistory;
    public string? SourceProcess;
}

internal static class ClipboardReader
{
    private static readonly uint CfPng = Native.RegisterClipboardFormat("PNG");
    private static readonly uint CfRtf = Native.RegisterClipboardFormat("Rich Text Format");
    private static readonly uint CfHtml = Native.RegisterClipboardFormat("HTML Format");
    private static readonly uint CfChromiumUrl = Native.RegisterClipboardFormat("Chromium internal source URL");
    private static readonly uint CfCanInclude = Native.RegisterClipboardFormat("CanIncludeInClipboardHistory");

    /// One attempt only. The dispatcher schedules retries without blocking input.
    public static RawClipboard? Read(IntPtr hwnd, uint sequence, ClipboardSettings settings)
    {
        if (!Native.OpenClipboard(hwnd)) return null;
        try
        {
            // Resolve the owner while holding the same clipboard snapshot as
            // the formats. A later update gets its own capture and policy check.
            if (Native.GetClipboardSequenceNumber() != sequence) return null;
            var owner = Native.ProcessNameOfWindow(Native.GetClipboardOwner());
            var foreground = Native.ProcessNameOfWindow(Native.GetForegroundWindow());
            var raw = new RawClipboard { SourceProcess = owner ?? foreground };
            if (foreground != null && CapturePolicy.IsIgnoredApp(foreground, settings)) return raw;
            uint f = 0;
            var name = new StringBuilder(256);
            while ((f = Native.EnumClipboardFormats(f)) != 0)
            {
                name.Clear();
                if (Native.GetClipboardFormatName(f, name, name.Capacity) > 0) raw.Formats.Add(name.ToString());
                else raw.Formats.Add("#" + f);
            }

            if (Native.IsClipboardFormatAvailable(CfCanInclude) && ReadBytes(CfCanInclude) is { Length: >= 4 } ci)
                raw.CanIncludeInHistory = BitConverter.ToInt32(ci, 0);
            if (Native.IsClipboardFormatAvailable(CfChromiumUrl) && ReadBytes(CfChromiumUrl) is { } url)
                raw.ChromiumSourceUrl = DecodeMaybeUnicode(url);

            var snapshot = new ClipboardSnapshot
            {
                Formats = raw.Formats, SourceProcess = raw.SourceProcess,
                ChromiumSourceUrl = raw.ChromiumSourceUrl, CanIncludeInHistory = raw.CanIncludeInHistory
            };
            if (!CapturePolicy.ShouldRecord(snapshot, settings)) return raw;
            if (Native.IsClipboardFormatAvailable(Native.CF_HDROP))
            {
                if (settings.KeepFiles) raw.Files = ReadFiles();
                return raw; // a file copy stops here: Explorer also offers names/icons that must not land as text/image
            }
            if (settings.KeepImages)
            {
                if (Native.IsClipboardFormatAvailable(CfPng)) raw.Png = ReadBytes(CfPng);
                else if (Native.IsClipboardFormatAvailable(Native.CF_DIB)) raw.Dib = ReadBytes(Native.CF_DIB);
            }
            if (raw.Png != null || raw.Dib != null)
            {
                // Some apps (Office) put text alongside the picture; image wins, like on the Mac.
                return raw;
            }
            if (settings.KeepText && Native.IsClipboardFormatAvailable(Native.CF_UNICODETEXT) && ReadBytes(Native.CF_UNICODETEXT) is { } t)
            {
                var text = Encoding.Unicode.GetString(t);
                var nul = text.IndexOf('\0');
                raw.Text = nul >= 0 ? text[..nul] : text;
                if (settings.CharacterLimit is int lim && raw.Text.Length > lim) return raw; // too big: no need for rich text
                if (Native.IsClipboardFormatAvailable(CfRtf)) raw.Rtf = ReadBytes(CfRtf);
                else if (Native.IsClipboardFormatAvailable(CfHtml)) raw.Html = ReadBytes(CfHtml);
            }
            return raw;
        }
        finally
        {
            Native.CloseClipboard();
        }
    }

    private static string DecodeMaybeUnicode(byte[] b)
    {
        // Chromium writes this format as UTF-16; fall back to UTF-8 if it doesn't look like it.
        var s = b.Length >= 2 && b[1] == 0 ? Encoding.Unicode.GetString(b) : Encoding.UTF8.GetString(b);
        return s.TrimEnd('\0');
    }

    private static byte[]? ReadBytes(uint format)
    {
        var h = Native.GetClipboardData(format);
        if (h == IntPtr.Zero) return null;
        var p = Native.GlobalLock(h);
        if (p == IntPtr.Zero) return null;
        try
        {
            var size = (int)Native.GlobalSize(h).ToUInt64();
            var bytes = new byte[size];
            Marshal.Copy(p, bytes, 0, size);
            return bytes;
        }
        finally { Native.GlobalUnlock(h); }
    }

    private static List<string> ReadFiles()
    {
        var list = new List<string>();
        var h = Native.GetClipboardData(Native.CF_HDROP);
        if (h == IntPtr.Zero) return list;
        var count = Native.DragQueryFile(h, 0xFFFFFFFF, null, 0);
        for (uint i = 0; i < count; i++)
        {
            var len = Native.DragQueryFile(h, i, null, 0);
            var sb = new StringBuilder((int)len + 1);
            Native.DragQueryFile(h, i, sb, len + 1);
            list.Add(sb.ToString());
        }
        return list;
    }

    /// <summary>Wraps a packed DIB in a BMP file header so WPF can decode it.</summary>
    public static byte[] DibToBmp(byte[] dib)
    {
        var headerSize = BitConverter.ToInt32(dib, 0);
        var bitCount = BitConverter.ToUInt16(dib, 14);
        var compression = BitConverter.ToUInt32(dib, 16);
        var clrUsed = BitConverter.ToUInt32(dib, 32);
        var masks = compression == 3 && headerSize == 40 ? 12 : 0;
        var colors = clrUsed != 0 ? (int)clrUsed : bitCount <= 8 ? 1 << bitCount : 0;
        var offset = 14 + headerSize + masks + colors * 4;
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        w.Write((byte)'B');
        w.Write((byte)'M');
        w.Write(14 + dib.Length);
        w.Write(0);
        w.Write(offset);
        w.Write(dib);
        return ms.ToArray();
    }

    /// <summary>Canonical PNG bytes for the clipboard image (hash = dedupe key).</summary>
    public static (byte[] Png, int Width, int Height)? ToCanonicalPng(byte[]? png, byte[]? dib)
    {
        try
        {
            BitmapSource frame;
            if (png != null)
            {
                var dec = new PngBitmapDecoder(new MemoryStream(png), BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                frame = dec.Frames[0];
            }
            else if (dib != null)
            {
                var dec = new BmpBitmapDecoder(new MemoryStream(DibToBmp(dib)), BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
                frame = dec.Frames[0];
            }
            else return null;
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(frame));
            using var ms = new MemoryStream();
            enc.Save(ms);
            return (ms.ToArray(), frame.PixelWidth, frame.PixelHeight);
        }
        catch (Exception e)
        {
            Debug.WriteLine($"clipboard image decode failed: {e.Message}");
            return null;
        }
    }
}

/// <summary>
/// Records clipboard changes into history. Reads on the UI thread (the clipboard is owned by a window),
/// then hashes, encodes and stores on one serial background queue so copy order is kept.
/// </summary>
internal sealed class ClipboardMonitor
{
    private readonly MessageWindow _window;
    private readonly ClipboardRepository _repo;
    private readonly RetentionService _retention;
    private readonly AppPaths _paths;
    private readonly Func<ClipboardSettings> _settings;
    private Task _tail = Task.CompletedTask;
    private bool _stopped;
    private uint? _acceptedTextSequence;
    private int _generation;
    private uint _suppressedSequence;

    /// <summary>The last clipboard sequence number fully processed (recorded or skipped).</summary>
    public uint ProcessedSequence { get; private set; }

    public ClipboardMonitor(MessageWindow window, ClipboardRepository repo, RetentionService retention, AppPaths paths, Func<ClipboardSettings> settings)
    {
        _window = window;
        _repo = repo;
        _retention = retention;
        _paths = paths;
        _settings = settings;
        _window.ClipboardUpdated += OnClipboardUpdated;
    }

    public void Start() => Native.AddClipboardFormatListener(_window.Handle);
    public Task Stop()
    {
        _stopped = true;
        Native.RemoveClipboardFormatListener(_window.Handle);
        // Only worker actions run on the chain, never dispatcher continuations.
        try { _tail.Wait(TimeSpan.FromSeconds(2)); } catch (AggregateException) { }
        return _tail;
    }

    public bool CanAppend(uint sequence) => _acceptedTextSequence == sequence && ProcessedSequence == sequence;

    // Enqueued on the dispatcher in event order, even during bursts of copies.
    public Task Enqueue(Action work) => _tail = _tail.ContinueWith(_ => work(),
        CancellationToken.None, TaskContinuationOptions.None, TaskScheduler.Default);

    public Task ClearAsync(string? directory)
    {
        _generation++;
        _acceptedTextSequence = null;
        return Enqueue(() => _repo.ClearUnpinned(directory));
    }

    /// <summary>Call right after our own clipboard write so it isn't re-captured as a fresh copy.</summary>
    public void SuppressCurrent(uint? sequence = null) => _suppressedSequence = sequence ?? Native.GetClipboardSequenceNumber();

    private void OnClipboardUpdated()
    {
        var seq = Native.GetClipboardSequenceNumber();
        var generation = ++_generation;
        _acceptedTextSequence = null;
        if (seq == _suppressedSequence) { ProcessedSequence = seq; return; }
        Dispatcher.CurrentDispatcher.BeginInvoke(DispatcherPriority.Background, () => ReadAndQueue(seq, generation));
    }

    private async void ReadAndQueue(uint seq, int generation)
    {
        try
        {
            var settings = _settings();
            for (var attempt = 0; attempt < 10; attempt++)
            {
                if (_stopped || generation != _generation || seq == _suppressedSequence ||
                    seq != Native.GetClipboardSequenceNumber()) return;
                var raw = ClipboardReader.Read(_window.Handle, seq, settings);
                if (raw == null) { await Task.Delay(15); continue; }
                if (raw.Text == null && raw.Files == null && raw.Png == null && raw.Dib == null) return;
                var createdAt = DateTime.Now;
                var savedText = false;
                await Enqueue(() => savedText = Persist(raw, settings, createdAt));
                if (savedText && generation == _generation && raw.Text is { } text && settings.KeepText &&
                    !ClipText.IsBlank(text) && (settings.CharacterLimit == null || text.Length <= settings.CharacterLimit))
                    _acceptedTextSequence = seq;
                return;
            }
        }
        catch (Exception e) { Debug.WriteLine($"clipboard capture failed: {e.GetType().Name}"); }
        finally { if (generation == _generation) ProcessedSequence = seq; }
    }

    private bool Persist(RawClipboard raw, ClipboardSettings s, DateTime createdAt)
    {
        ClipItem? item = null;
        Action<ClipItem>? writeSidecar = null;

        if (raw.Files != null)
        {
            if (!s.KeepFiles || raw.Files.Count == 0) return false;
            var joined = string.Join("\n", raw.Files);
            item = new ClipItem
            {
                Kind = ClipKind.File, TextContent = joined, PreviewText = ClipText.FilesPreview(raw.Files),
                ContentHash = ClipText.Sha256(joined), SourceApp = raw.SourceProcess, CreatedAt = createdAt,
            };
        }
        else if (raw.Png != null || raw.Dib != null)
        {
            if (!s.KeepImages) return false;
            if (ClipboardReader.ToCanonicalPng(raw.Png, raw.Dib) is not { } img) return false;
            var hash = ClipText.Sha256(img.Png);
            item = new ClipItem
            {
                Kind = ClipKind.Image, ImagePath = $"images/{hash}.png", ImageWidth = img.Width, ImageHeight = img.Height,
                PreviewText = ClipText.ImagePreview(img.Width, img.Height), ContentHash = hash, SourceApp = raw.SourceProcess, CreatedAt = createdAt,
            };
            writeSidecar = it => WritePrivate(_repo.Resolve(it.ImagePath!), img.Png);
        }
        else if (raw.Text != null)
        {
            if (!s.KeepText || ClipText.IsBlank(raw.Text)) return false;
            if (s.CharacterLimit is int lim && raw.Text.Length > lim) return false;
            var hash = ClipText.Sha256(raw.Text);
            item = new ClipItem
            {
                Kind = ClipKind.Text, TextContent = raw.Text, PreviewText = ClipText.Preview(raw.Text),
                ContentHash = hash, SourceApp = raw.SourceProcess, CreatedAt = createdAt,
            };
            var rich = RichText(raw, hash);
            if (rich != null)
            {
                item.RichTextPath = rich.Value.Relative;
                writeSidecar = it => WritePrivate(_repo.Resolve(rich.Value.Relative), rich.Value.Bytes);
            }
        }
        if (item == null) return false;

        var (stored, isNew) = _repo.InsertOrTouch(item, s.MoveToTopOnUse);
        if (isNew)
        {
            // Row first, then sidecar: every file on disk already has its row (the orphan sweep relies on it).
            if (writeSidecar != null)
            {
                try { writeSidecar(stored); }
                catch (Exception e)
                {
                    Debug.WriteLine($"sidecar write failed: {e.Message}");
                    if (stored.Kind == ClipKind.Image) _repo.Delete(stored.Id);
                    else _repo.UpdateText(stored.Id, stored.TextContent!, stored.ContentHash); // keep the text, drop formatting
                }
            }
            try { _retention.Trim(); }
            catch (Exception e) { AppHost.Log($"History trim or archive failed: {e.GetType().Name}"); }
        }
        else if (stored.Kind == ClipKind.Text && stored.RichTextPath == null && raw.Rtf != null && RichText(raw, stored.ContentHash) is { } r)
        {
            // A re-copy fills in formatting a row was stored without (native RTF only, like the Mac).
            try
            {
                WritePrivate(_repo.Resolve(r.Relative), r.Bytes);
                _repo.SetRichTextPath(stored.Id, r.Relative);
            }
            catch { /* keep plain */ }
        }
        return item.Kind == ClipKind.Text && stored.Kind == ClipKind.Text &&
               _repo.Get(stored.Id)?.ContentHash == item.ContentHash;
    }

    private static (string Relative, byte[] Bytes)? RichText(RawClipboard raw, string hash)
    {
        if (raw.Rtf is { Length: > 0 } rtf)
        {
            var end = Array.IndexOf(rtf, (byte)0);
            return ($"richtext/{hash}.rtf", end >= 0 ? rtf[..end] : rtf);
        }
        if (raw.Html is { Length: > 0 } html && CfHtml.ExtractFragment(html) is { } fragment)
        {
            var clean = HtmlSanitizer.Sanitize(fragment);
            return ($"richtext/{hash}.html", Encoding.UTF8.GetBytes(clean));
        }
        return null;
    }

    private static void WritePrivate(string path, byte[] bytes)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllBytes(path, bytes);
    }
}

/// <summary>Writes history items/snippets to the clipboard and optionally pastes into the previous app.</summary>
internal sealed class Paster
{
    private readonly ClipboardRepository _repo;
    private readonly ClipboardMonitor _monitor;
    private readonly Func<ClipboardSettings> _settings;

    private const string PasteMarkerFormat = "com.mukker.paste-operation";
    private static readonly uint PasteMarkerId = Native.RegisterClipboardFormat(PasteMarkerFormat);

    internal readonly record struct ClipboardWrite(uint Sequence, byte[] Marker)
    {
        public static bool TryWrite(DataObject data, out ClipboardWrite write)
        {
            var marker = Guid.NewGuid().ToByteArray();
            using var stream = new MemoryStream(marker);
            data.SetData(PasteMarkerFormat, stream, false);
            if (!SetClipboard(data))
            {
                write = default;
                return false;
            }
            write = new ClipboardWrite(Native.GetClipboardSequenceNumber(), marker);
            return true;
        }

        public bool IsCurrent()
        {
            if (Sequence == 0 || Native.GetClipboardSequenceNumber() != Sequence
                || PasteMarkerId == 0 || !Native.OpenClipboard(IntPtr.Zero)) return false;
            try
            {
                if (Native.GetClipboardSequenceNumber() != Sequence) return false;
                var data = Native.GetClipboardData(PasteMarkerId);
                if (data == IntPtr.Zero || Native.GlobalSize(data).ToUInt64() < (ulong)Marker.Length) return false;
                var bytes = Native.GlobalLock(data);
                if (bytes == IntPtr.Zero) return false;
                try
                {
                    for (var index = 0; index < Marker.Length; index++)
                        if (Marshal.ReadByte(bytes, index) != Marker[index]) return false;
                    return Native.GetClipboardSequenceNumber() == Sequence;
                }
                finally { Native.GlobalUnlock(data); }
            }
            finally { Native.CloseClipboard(); }
        }
    }

    public Paster(ClipboardRepository repo, ClipboardMonitor monitor, Func<ClipboardSettings> settings)
    {
        _repo = repo;
        _monitor = monitor;
        _settings = settings;
    }

    public static bool SetClipboard(DataObject data)
    {
        for (var i = 0; i < 10; i++)
        {
            try
            {
                System.Windows.Clipboard.SetDataObject(data, true);
                return true;
            }
            catch (COMException) { Thread.Sleep(30); }
            catch (ExternalException) { Thread.Sleep(30); }
        }
        return false;
    }

    public DataObject BuildData(ClipItem item, bool plainText)
    {
        var data = new DataObject();
        switch (item.Kind)
        {
            case ClipKind.Text:
                data.SetText(item.TextContent ?? "", TextDataFormat.UnicodeText);
                if (!plainText && item.RichTextPath is { } rp)
                {
                    try
                    {
                        var bytes = File.ReadAllBytes(_repo.Resolve(rp));
                        if (rp.EndsWith(".rtf", StringComparison.OrdinalIgnoreCase))
                            data.SetData(DataFormats.Rtf, Encoding.Default.GetString(bytes));
                        else
                            data.SetData("HTML Format", new MemoryStream(CfHtml.Build(Encoding.UTF8.GetString(bytes))));
                    }
                    catch { /* sidecar gone: plain text still pastes */ }
                }
                break;
            case ClipKind.Image:
                if (item.ImagePath is { } ip && File.Exists(_repo.Resolve(ip)))
                {
                    var png = File.ReadAllBytes(_repo.Resolve(ip));
                    var bmp = new BitmapImage();
                    bmp.BeginInit();
                    bmp.CacheOption = BitmapCacheOption.OnLoad;
                    bmp.StreamSource = new MemoryStream(png);
                    bmp.EndInit();
                    bmp.Freeze();
                    data.SetImage(bmp);
                    data.SetData("PNG", new MemoryStream(png));
                }
                break;
            case ClipKind.File:
                var files = new StringCollection();
                foreach (var f in (item.TextContent ?? "").Split('\n', StringSplitOptions.RemoveEmptyEntries)) files.Add(f);
                data.SetFileDropList(files);
                break;
        }
        return data;
    }

    /// <summary>The window and UI Automation element focused when the operation began.</summary>
    internal readonly record struct Target(IntPtr Window, int ProcessId, uint ThreadId, IntPtr Focus, int[] RuntimeId)
    {
        private static readonly TimeSpan FocusBudget = TimeSpan.FromMilliseconds(75);
        private static readonly SemaphoreSlim FocusProbe = new(1, 1);

        public static async Task<Target?> CaptureAsync()
        {
            var window = Native.GetForegroundWindow();
            var thread = Native.GetWindowThreadProcessId(window, out var process);
            var focus = FocusedControl(thread);
            if (thread == 0 || process == 0 || focus == IntPtr.Zero) return null;
            var runtimeId = await ReadFocusedId((int)process).ConfigureAwait(false);
            if (runtimeId is not { Length: > 0 }) return null;
            var target = new Target(window, (int)process, thread, focus, runtimeId);
            return target.IsNativeFocused ? target : null;
        }

        public bool IsValid => Native.GetWindowThreadProcessId(Window, out var pid) == ThreadId && pid == (uint)ProcessId;

        public bool IsNativeFocused => IsValid && Native.GetForegroundWindow() == Window
            && FocusedControl(ThreadId) == Focus && Native.GetForegroundWindow() == Window;

        public async Task<bool> IsElementFocusedAsync()
        {
            if (!IsNativeFocused) return false;
            var current = await ReadFocusedId(ProcessId);
            return current != null && current.SequenceEqual(RuntimeId);
        }

        private static async Task<int[]?> ReadFocusedId(int processId)
        {
            // A timed-out UIA call may still be running in its provider. Keep
            // the slot until the worker exits instead of launching more calls.
            if (!FocusProbe.Wait(0)) return null;
            var probe = Task.Run(() =>
            {
                try
                {
                    var element = AutomationElement.FocusedElement;
                    return element?.Current.ProcessId == processId ? element.GetRuntimeId() : null;
                }
                catch { return null; }
                finally { FocusProbe.Release(); }
            });
            return await Task.WhenAny(probe, Task.Delay(FocusBudget)).ConfigureAwait(false) == probe
                ? await probe.ConfigureAwait(false) : null;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct GuiThreadInfo
    {
        public uint Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public Native.RECT CaretRect;
    }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetGUIThreadInfo(uint threadId, ref GuiThreadInfo info);

    private static IntPtr FocusedControl(uint thread)
    {
        if (thread == 0) return IntPtr.Zero;
        var info = new GuiThreadInfo { Size = (uint)Marshal.SizeOf<GuiThreadInfo>() };
        return GetGUIThreadInfo(thread, ref info) ? info.Focus : IntPtr.Zero;
    }

    /// <summary>Copies a history item and optionally pastes it into the popup’s captured destination.</summary>
    public void Paste(ClipItem item, Target? target, IntPtr popup = default, bool plainText = false, bool pasteIntoTarget = true)
    {
        DataObject data;
        try { data = BuildData(item, plainText); }
        catch (IOException) { ShowNotice(PasteResult.CopyFailed); return; }
        catch (UnauthorizedAccessException) { ShowNotice(PasteResult.CopyFailed); return; }
        catch (NotSupportedException) { ShowNotice(PasteResult.CopyFailed); return; }
        catch (FormatException) { ShowNotice(PasteResult.CopyFailed); return; }
        if (data.GetFormats().Length == 0 || !ClipboardWrite.TryWrite(data, out var write))
        {
            ShowNotice(PasteResult.CopyFailed);
            return;
        }
        if (!write.IsCurrent())
        {
            ShowNotice(PasteResult.ClipboardChanged);
            return;
        }
        _monitor.SuppressCurrent(write.Sequence);
        var settings = _settings();
        if (settings.MoveToTopOnUse)
        {
            var usedAt = DateTime.Now;
            _ = _monitor.Enqueue(() => _repo.Touch(item.Id, usedAt));
        }
        Deliver(target, popup, write, pasteIntoTarget && settings.AutoPasteEnabled, ShowNotice);
    }

    /// <summary>Copies a snippet or dictated text so it also lands in history.</summary>
    public void PasteText(string text, Target? target, IntPtr popup = default, bool pasteIntoTarget = true,
        Action<PasteResult>? completion = null)
    {
        completion ??= ShowNotice;
        var data = new DataObject();
        data.SetText(text, TextDataFormat.UnicodeText);
        if (!ClipboardWrite.TryWrite(data, out var write))
        {
            completion(PasteResult.CopyFailed);
            return;
        }
        if (!write.IsCurrent())
        {
            completion(PasteResult.ClipboardChanged);
            return;
        }
        Deliver(target, popup, write, pasteIntoTarget && _settings().AutoPasteEnabled,
            completion);
    }

    public static void CopyText(string text)
    {
        var data = new DataObject();
        data.SetText(text, TextDataFormat.UnicodeText);
        SetClipboard(data);
    }

    private static void Deliver(Target? target, IntPtr popup, ClipboardWrite write, bool pasteIntoTarget,
        Action<PasteResult> completion)
    {
        if (!pasteIntoTarget) { completion(PasteResult.Copied); return; }
        if (target is not { IsValid: true } destination) { completion(PasteResult.FocusChanged); return; }

        // Only a paste explicitly initiated in the popup may restore focus.
        // Dictation must still have its original target focused.
        if (popup != IntPtr.Zero && Native.GetForegroundWindow() == popup)
            Native.ForceForeground(destination.Window);
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(80) };
        timer.Tick += async (_, _) =>
        {
            timer.Stop();
            var elementMatches = await destination.IsElementFocusedAsync();
            var keys = Native.PasteKeys();
            if (!write.IsCurrent()) { completion(PasteResult.ClipboardChanged); return; }
            var focusMatches = elementMatches && destination.IsNativeFocused;
            var failure = PasteReadiness.Validate(write.Sequence, Native.GetClipboardSequenceNumber(), focusMatches);
            if (failure is { } result) { completion(result); return; }
            var sent = Native.SendInput((uint)keys.Length, keys, Marshal.SizeOf<Native.INPUT>());
            completion(sent == keys.Length ? PasteResult.Sent : PasteResult.PasteFailed);
        };
        timer.Start();
    }

    private Window? _notice;

    private void ShowNotice(PasteResult result)
    {
        if (result.Notice() is not { } message) return;
        _notice?.Close();
        var cursor = System.Windows.Forms.Cursor.Position;
        var screen = System.Windows.Forms.Screen.FromPoint(cursor).WorkingArea;
        var notice = new Window
        {
            WindowStyle = WindowStyle.None, ShowActivated = false, ResizeMode = ResizeMode.NoResize,
            Topmost = true, ShowInTaskbar = false, IsHitTestVisible = false,
            SizeToContent = SizeToContent.WidthAndHeight,
            Content = new System.Windows.Controls.TextBlock { Text = message, Margin = new Thickness(14, 8, 14, 8) },
        };
        notice.SourceInitialized += (_, _) =>
        {
            var hwnd = new System.Windows.Interop.WindowInteropHelper(notice).Handle;
            var style = Native.GetWindowLong(hwnd, Native.GWL_EXSTYLE);
            Native.SetWindowLong(hwnd, Native.GWL_EXSTYLE, style | Native.WS_EX_NOACTIVATE | Native.WS_EX_TRANSPARENT);
            Native.SetWindowPos(hwnd, IntPtr.Zero, screen.Left + 24, screen.Top + 48, 0, 0,
                Native.SWP_NOSIZE | Native.SWP_NOZORDER | Native.SWP_NOACTIVATE);
        };
        _notice = notice;
        notice.Show();
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2.5) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            if (_notice != notice) return;
            _notice = null;
            notice.Close();
        };
        timer.Start();
    }
}

/// <summary>Double-tap Ctrl+C within 0.5 s appends the new copy onto the previous text item.</summary>
internal sealed class FastAppendService : IDisposable
{
    private readonly ClipboardRepository _repo;
    private readonly ClipboardMonitor _monitor;
    private readonly Func<ClipboardSettings> _settings;
    private readonly Native.LowLevelKeyboardProc _proc;
    private IntPtr _hook;
    private DateTime _lastCopy = DateTime.MinValue;

    public FastAppendService(ClipboardRepository repo, ClipboardMonitor monitor, Func<ClipboardSettings> settings)
    {
        _repo = repo;
        _monitor = monitor;
        _settings = settings;
        _proc = HookProc;
    }

    /// <summary>Installs or removes the keyboard hook to match the setting.</summary>
    public void Sync()
    {
        var want = _settings().FastAppendEnabled;
        if (want && _hook == IntPtr.Zero)
            _hook = Native.SetWindowsHookEx(Native.WH_KEYBOARD_LL, _proc, Native.GetModuleHandle(null), 0);
        else if (!want && _hook != IntPtr.Zero)
        {
            Native.UnhookWindowsHookEx(_hook);
            _hook = IntPtr.Zero;
        }
    }

    private IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0 && (wParam == (IntPtr)Native.WM_KEYDOWN || wParam == (IntPtr)Native.WM_SYSKEYDOWN))
        {
            var k = Marshal.PtrToStructure<Native.KBDLLHOOKSTRUCT>(lParam);
            var ctrl = (Native.GetAsyncKeyState(0x11) & 0x8000) != 0;
            var injected = (k.flags & 0x10) != 0 && k.dwExtraInfo == Native.MukkerInputTag;
            if (k.vkCode == 0x43 && ctrl && !injected && (k.flags & 0x80) == 0)
            {
                var now = DateTime.UtcNow;
                if ((now - _lastCopy).TotalSeconds <= 0.5)
                {
                    _lastCopy = DateTime.MinValue;
                    // Return immediately: a low-level hook must not block. Merge once the copy is recorded.
                    Application.Current.Dispatcher.BeginInvoke(async () => await MergeAsync());
                }
                else _lastCopy = now;
            }
        }
        return Native.CallNextHookEx(_hook, nCode, wParam, lParam);
    }

    private async Task MergeAsync()
    {
        await Task.Delay(120);
        // Wait (up to 1 s) until the monitor has processed the second copy.
        for (var i = 0; i < 20 && _monitor.ProcessedSequence != Native.GetClipboardSequenceNumber(); i++)
            await Task.Delay(50);
        var sequence = Native.GetClipboardSequenceNumber();
        if (!_monitor.CanAppend(sequence)) return;
        string copied;
        try { copied = System.Windows.Clipboard.ContainsText() ? System.Windows.Clipboard.GetText() : ""; }
        catch { return; }
        if (ClipText.IsBlank(copied) || sequence != Native.GetClipboardSequenceNumber()) return;
        var settings = _settings();
        if (!settings.FastAppendEnabled || !settings.KeepText) return;
        try
        {
            var plan = FastAppend.Plan(_repo.NewestTexts(2), copied, settings.SeparatorString);
            if (plan is not { } p || (settings.CharacterLimit is int limit && p.Merged.Length > limit)) return;

            var committed = false;
            var when = DateTime.Now;
            await _monitor.Enqueue(() =>
            {
                if (sequence == Native.GetClipboardSequenceNumber())
                    committed = _repo.TryMergeText(p.Target, p.Newest, p.Merged, when);
            });
            if (!committed) return;

            if (_settings().FastAppendBackToClipboard && sequence == Native.GetClipboardSequenceNumber())
            {
                var data = new DataObject();
                data.SetText(p.Merged, TextDataFormat.UnicodeText);
                if (Paster.ClipboardWrite.TryWrite(data, out var write) && write.IsCurrent())
                    _monitor.SuppressCurrent(write.Sequence);
            }
            if (_settings().PlayAppendSound) System.Media.SystemSounds.Asterisk.Play();
        }
        catch (Exception e)
        {
            AppHost.Log($"Fast append failed: {e.GetType().Name}");
        }
    }

    public void Dispose()
    {
        if (_hook != IntPtr.Zero) Native.UnhookWindowsHookEx(_hook);
        _hook = IntPtr.Zero;
    }
}

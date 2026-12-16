using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using Mukker.App.Interop;
using Mukker.App.Snippets;
using Mukker.Core.Settings;
using Mukker.Core.Storage;

namespace Mukker.App.Popup;

/// <summary>Shows/hides the popup and remembers which window to paste back into.</summary>
internal sealed class PopupController
{
    private readonly AppHost _host;
    private PopupWindow? _window;
    private CancellationTokenSource? _pendingOpen;
    public Clipboard.Paster.Target? TargetWindow { get; private set; }

    public PopupController(AppHost host) => _host = host;

    /// <summary>The hotkey toggles: a second press closes the popup.</summary>
    public void Toggle()
    {
        if (_pendingOpen != null || _window is { IsVisible: true })
        {
            CancelPendingOpen();
            _window?.HidePopup();
            return;
        }
        Show();
    }

    public async void Show()
    {
        CancelPendingOpen();
        using var request = new CancellationTokenSource();
        _pendingOpen = request;
        var token = request.Token;
        var foreground = Native.GetForegroundWindow();
        try
        {
            var ready = await _host.WaitForStartupSweep().WaitAsync(token);
            token.ThrowIfCancellationRequested();
            if (Native.GetForegroundWindow() != foreground) return;
            // Capture the target before we activate, or we lose it.
            var target = Native.IsOwnWindow(foreground) ? null : await Clipboard.Paster.Target.CaptureAsync();
            token.ThrowIfCancellationRequested();
            if (Native.GetForegroundWindow() != foreground) return;
            TargetWindow = target;
            _window ??= new PopupWindow(_host, this);
            _window.ShowPopup(filterExpired: !ready);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        finally
        {
            if (_pendingOpen == request) _pendingOpen = null;
        }
    }

    private void CancelPendingOpen()
    {
        var pendingOpen = _pendingOpen;
        _pendingOpen = null;
        pendingOpen?.Cancel();
    }

    public void Restore()
    {
        if (TargetWindow is { IsValid: true } target && Native.IsOwnWindow(Native.GetForegroundWindow()))
            Native.ForceForeground(target.Window);
    }
}

public partial class PopupWindow : Window
{
    public const double BaseWidth = 820, BaseHeight = 480;
    private const int PageSize = 50;

    private readonly AppHost _host;
    private readonly PopupController _controller;
    private readonly ObservableCollection<PopupRow> _rows = new();
    private SnippetCollection? _collection; // drilled-in collection, null at top level
    private CancellationTokenSource? _resultsRequest;
    private CancellationTokenSource? _previewRequest;
    private bool _changingScope;
    private bool _filterExpired;
    private ClipboardRepository.HistoryCursor? _nextClipCursor;
    private bool _modal;
    private bool _hiding;

    internal PopupWindow(AppHost host, PopupController controller)
    {
        _host = host;
        _controller = controller;
        InitializeComponent();
        Results.ItemsSource = _rows;
        Deactivated += (_, _) => { if (!_modal) HidePopup(restoreFocus: false); };
        PreviewKeyDown += WindowKeyDown;
        SourceInitialized += (_, _) =>
        {
            // A tool window: no Alt+Tab entry.
            var hwnd = new WindowInteropHelper(this).Handle;
            const int GWL_EXSTYLE = -20, WS_EX_TOOLWINDOW = 0x80;
            SetWindowLong(hwnd, GWL_EXSTYLE, GetWindowLong(hwnd, GWL_EXSTYLE) | WS_EX_TOOLWINDOW);
        };
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern int GetWindowLong(IntPtr h, int i);
    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern int SetWindowLong(IntPtr h, int i, int v);

    private ClipboardSettings Settings => _host.Settings.Current.Clipboard;
    private ClipboardRepository.PopupHistoryCutoffs? HistoryCutoffs => _filterExpired
        ? new ClipboardRepository.PopupHistoryCutoffs(Settings, DateTime.Now) : null;

    internal void ShowPopup(bool filterExpired)
    {
        _filterExpired = filterExpired;
        ApplyAppearance();
        ChangeScope(null);
        Show();
        Native.ForceForeground(new WindowInteropHelper(this).Handle);
        Activate();
        Search.Focus();
        Keyboard.Focus(Search);
    }

    internal void HidePopup(bool restoreFocus = true)
    {
        if (_hiding || !IsVisible) return;
        _hiding = true;
        CancelResults();
        CancelPreview();
        Hide();
        _hiding = false;
        if (restoreFocus) _controller.Restore();
    }

    /// <summary>Sized as a percentage of the work area of the screen with the cursor, keeping the 820×480 ratio.</summary>
    private void ApplyAppearance()
    {
        var s = Settings;
        var cursor = System.Windows.Forms.Cursor.Position;
        var screen = System.Windows.Forms.Screen.FromPoint(cursor);
        var dpi = VisualTreeHelper.GetDpi(this);
        var scale = GetScaleForScreen(screen) ?? dpi.DpiScaleX;
        var work = screen.WorkingArea;
        var workW = work.Width / scale;
        var workH = work.Height / scale;
        var pct = Math.Clamp(s.PopupSizePercent, 0.3, 0.9);
        var fit = Math.Min(workW * pct / BaseWidth, workH * pct / BaseHeight);
        Width = BaseWidth * fit + 20;   // + shadow margin
        Height = BaseHeight * fit + 20;
        Left = work.Left / scale + (workW - Width) / 2;
        Top = work.Top / scale + (workH - Height) / 2;

        var highContrast = SystemParameters.HighContrast;
        var systemBackground = highContrast ? SystemColors.WindowColor
            : UsesDarkTheme() ? Color.FromRgb(32, 32, 34) : Colors.White;
        var background = !highContrast && s.PopupCustomBackgroundEnabled
            ? ParseColor(s.PopupBackgroundColor, systemBackground) : systemBackground;
        var foreground = highContrast ? SystemColors.WindowTextColor : ContrastingForeground(background);
        var muted = s.PopupCustomBackgroundEnabled || highContrast ? foreground
            : foreground == Colors.White ? Color.FromRgb(200, 200, 204) : Color.FromRgb(74, 74, 78);
        Resources["PopupForeground"] = new SolidColorBrush(foreground);
        Resources["PopupMuted"] = new SolidColorBrush(muted);
        Resources["PopupDivider"] = new SolidColorBrush(Color.FromArgb(60, foreground.R, foreground.G, foreground.B));
        Resources["PopupHover"] = new SolidColorBrush(Color.FromArgb(24, foreground.R, foreground.G, foreground.B));
        Resources["PopupSelection"] = highContrast ? SystemColors.HighlightBrush
            : new SolidColorBrush(Color.FromRgb(35, 83, 171));
        Resources["PopupSelectedForeground"] = highContrast ? SystemColors.HighlightTextBrush : Brushes.White;
        Bezel.Background = new SolidColorBrush(background);
        Bezel.BorderBrush = new SolidColorBrush(ParseColor(s.PopupBezelColor, Color.FromRgb(0xE6, 0x97, 0x18)));
        Bezel.BorderThickness = new Thickness(s.PopupBezelEnabled ? Math.Clamp(s.PopupBezelWidth, 0, 12) : 1);
        if (!s.PopupBezelEnabled || highContrast) Bezel.BorderBrush = (Brush)Resources["PopupDivider"];
    }

    private static bool UsesDarkTheme()
    {
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
        return key?.GetValue("AppsUseLightTheme") is 0;
    }

    private static Color ContrastingForeground(Color color)
    {
        static double Linear(byte channel)
        {
            double value = channel / 255.0;
            return value <= 0.04045 ? value / 12.92 : Math.Pow((value + 0.055) / 1.055, 2.4);
        }
        double luminance = 0.2126 * Linear(color.R) + 0.7152 * Linear(color.G) + 0.0722 * Linear(color.B);
        return luminance > 0.179 ? Colors.Black : Colors.White;
    }

    private static double? GetScaleForScreen(System.Windows.Forms.Screen screen)
    {
        try
        {
            var pt = new Native.POINT { X = screen.Bounds.Left + 1, Y = screen.Bounds.Top + 1 };
            var mon = Native.MonitorFromPoint(pt, 2);
            if (Native.GetDpiForMonitor(mon, 0, out var dx, out _) == 0) return dx / 96.0;
        }
        catch { }
        return null;
    }

    /// <summary>"#RRGGBB" or "#RRGGBBAA" (the Mac app's storage format).</summary>
    public static Color ParseColor(string hex, Color fallback)
    {
        try
        {
            var h = hex.TrimStart('#');
            if (h.Length is not (6 or 8)) return fallback;
            var r = Convert.ToByte(h[..2], 16);
            var g = Convert.ToByte(h[2..4], 16);
            var b = Convert.ToByte(h[4..6], 16);
            var a = h.Length == 8 ? Convert.ToByte(h[6..8], 16) : (byte)255;
            return Color.FromArgb(a, r, g, b);
        }
        catch { return fallback; }
    }

    public static string ToHex(Color c) => $"#{c.R:X2}{c.G:X2}{c.B:X2}{c.A:X2}";

    // MARK: - Results

    private void CancelResults()
    {
        _resultsRequest?.Cancel();
        _resultsRequest = null;
        _nextClipCursor = null;
    }

    private void SetResultsStatus(string? text)
    {
        ResultsStatus.Text = text ?? "";
        ResultsStatus.Visibility = text == null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Rebuild(bool keepSelection = false, string? selectedKey = null,
        bool debounce = false, int? preferredIndex = null)
    {
        if (keepSelection) selectedKey ??= KeyOf(Results.SelectedItem as PopupRow);
        CancelResults();
        _rows.Clear();
        UpdatePreview(null);
        Placeholder.Visibility = Search.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        var query = Search.Text.Trim();
        SetResultsStatus(query.Length == 0 ? "Loading…" : "Searching…");
        _ = RebuildAsync(query, _collection, selectedKey, preferredIndex, debounce);
    }

    private async Task RebuildAsync(string query, SnippetCollection? collection, string? selectedKey,
        int? preferredIndex, bool debounce)
    {
        using var request = new CancellationTokenSource();
        _resultsRequest = request;
        var token = request.Token;
        try
        {
            if (debounce && query.Length > 0) await Task.Delay(120, token);
            var cutoffs = HistoryCutoffs;
            var (rows, nextCursor) = await Task.Run(() => ReadResults(query, collection, cutoffs, token), token);
            token.ThrowIfCancellationRequested();
            foreach (var row in rows) _rows.Add(row);
            _nextClipCursor = nextCursor;
            var restore = selectedKey == null ? null : rows.FirstOrDefault(row => KeyOf(row) == selectedKey);
            if (restore == null && preferredIndex is int index && rows.Count > 0)
                restore = rows.Skip(Math.Clamp(index, 0, rows.Count - 1)).FirstOrDefault(row => row.Selectable);
            Results.SelectedItem = restore ?? rows.FirstOrDefault(row => row.Selectable);
            if (Results.SelectedItem != null) Results.ScrollIntoView(Results.SelectedItem);
            SetResultsStatus(Results.SelectedItem != null ? null
                : query.Length > 0 ? "No matches. Try different search terms."
                : collection != null ? "This collection is empty."
                : "Clipboard history is empty. Copy something to see it here.");
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception ex)
        {
            if (token.IsCancellationRequested) return;
            AppHost.Log($"popup results: {ex.GetType().Name}");
            SetResultsStatus("Couldn’t load results.");
        }
        finally
        {
            if (_resultsRequest == request) _resultsRequest = null;
        }
    }

    private (List<PopupRow> Rows, ClipboardRepository.HistoryCursor? NextCursor) ReadResults(
        string query, SnippetCollection? collection, ClipboardRepository.PopupHistoryCutoffs? cutoffs,
        CancellationToken token)
    {
        var rows = new List<PopupRow>();
        if (collection != null)
        {
            rows.Add(new HeaderRow(collection.Name, canGoBack: true));
            rows.AddRange(_host.Snippets.SearchByName(query, collection.Id, cancellationToken: token)
                .Select(s => new SnippetRow(s, collection.Name)));
            return (rows, null);
        }

        if (query.Length == 0)
        {
            var collections = _host.Snippets.CollectionsWithSnippetCounts(token);
            if (collections.Count > 0)
            {
                rows.Add(new HeaderRow("Collections"));
                rows.AddRange(collections.Select(c => new CollectionRow(c.Collection, c.Count)));
            }
        }
        else
        {
            var matches = _host.Snippets.SearchByName(query, limit: 50, cancellationToken: token);
            if (matches.Count > 0)
            {
                token.ThrowIfCancellationRequested();
                var names = _host.Snippets.Collections().ToDictionary(c => c.Id, c => c.Name);
                rows.Add(new HeaderRow("Snippets"));
                rows.AddRange(matches.Select(s => new SnippetRow(s, names.GetValueOrDefault(s.CollectionId, ""))));
            }
        }

        var (clips, nextCursor) = _host.Clips.PopupPage(query, null, PageSize, token, cutoffs);
        if (clips.Count > 0)
        {
            rows.Add(new HeaderRow("Clipboard History"));
            rows.AddRange(clips.Select(item => new ClipRow(item)));
        }
        return (rows, nextCursor);
    }

    private static string? KeyOf(PopupRow? r) => r switch
    {
        ClipRow c => "c" + c.Item.Id,
        SnippetRow s => "s" + s.Snippet.Id,
        CollectionRow c => "k" + c.Collection.Id,
        _ => null,
    };

    private async Task LoadMoreClipsAsync()
    {
        if (_nextClipCursor is not { } after || _collection != null || _resultsRequest != null) return;
        var query = Search.Text.Trim();
        using var request = new CancellationTokenSource();
        _resultsRequest = request;
        var token = request.Token;
        try
        {
            var existing = _rows.OfType<ClipRow>().Select(row => row.Item.Id).ToHashSet();
            do
            {
                var cutoffs = HistoryCutoffs;
                var (clips, nextCursor) = await Task.Run(() => _host.Clips.PopupPage(query, after, PageSize, token, cutoffs), token);
                token.ThrowIfCancellationRequested();
                _nextClipCursor = nextCursor;
                var additions = clips.Where(clip => existing.Add(clip.Id)).ToList();
                foreach (var clip in additions) _rows.Add(new ClipRow(clip));
                if (additions.Count > 0 || nextCursor is not { } next) break;
                after = next;
            } while (true);
            SetResultsStatus(null);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception ex)
        {
            if (token.IsCancellationRequested) return;
            AppHost.Log($"popup history page: {ex.GetType().Name}");
            _nextClipCursor = null;
            SetResultsStatus("Couldn’t load more clipboard history.");
        }
        finally
        {
            if (_resultsRequest == request) _resultsRequest = null;
        }
    }

    private void ResultsScrolled(object sender, ScrollChangedEventArgs e)
    {
        if (e.VerticalOffset + e.ViewportHeight >= e.ExtentHeight - 120) _ = LoadMoreClipsAsync();
    }

    private void SearchChanged(object sender, TextChangedEventArgs e)
    {
        if (!_changingScope && IsVisible) Rebuild(keepSelection: true, debounce: true);
    }

    private void MoveSelection(int delta)
    {
        var i = Results.SelectedIndex;
        var direction = Math.Sign(delta);
        var remaining = Math.Abs(delta);
        var next = i;
        while (remaining > 0)
        {
            i += direction;
            if (i < 0 || i >= _rows.Count) break;
            if (!_rows[i].Selectable) continue;
            remaining--;
            next = i;
        }
        if (next != Results.SelectedIndex && next >= 0)
        {
            Results.SelectedIndex = next;
            Results.ScrollIntoView(_rows[next]);
        }
        if (delta > 0 && next >= _rows.Count - 5) _ = LoadMoreClipsAsync();
    }

    // MARK: - Keys

    private void SearchKeyDown(object sender, KeyEventArgs e)
    {
        var ctrl = Keyboard.Modifiers.HasFlag(ModifierKeys.Control);
        var shift = Keyboard.Modifiers.HasFlag(ModifierKeys.Shift);
        switch (e.Key)
        {
            case Key.Down: MoveSelection(1); break;
            case Key.Up: MoveSelection(-1); break;
            case Key.PageDown: MoveSelection(8); break;
            case Key.PageUp: MoveSelection(-8); break;
            case Key.Enter: ActivateRow(Results.SelectedItem as PopupRow, plainText: false); break;
            case Key.Left when Search.CaretIndex == 0 && Search.SelectionLength == 0 && _collection != null: DrillOut(); break;
            case Key.Back when Search.Text.Length == 0 && _collection != null: DrillOut(); break;
            case Key.Right when Search.CaretIndex == Search.Text.Length && Results.SelectedItem is CollectionRow c: DrillIn(c.Collection); break;
            case Key.C when ctrl && Search.SelectionLength == 0: CopyOnly(Results.SelectedItem as PopupRow); break;
            case Key.V when ctrl && shift: ActivateRow(Results.SelectedItem as PopupRow, plainText: true); break;
            default: return;
        }
        e.Handled = true;
    }

    private void WindowKeyDown(object sender, KeyEventArgs e)
    {
        var ctrl = Keyboard.Modifiers.HasFlag(ModifierKeys.Control);
        if (e.Key == Key.Escape) { HidePopup(); e.Handled = true; }
        else if (ctrl && e.Key == Key.OemComma) { HidePopup(restoreFocus: false); _host.OpenSettings(); e.Handled = true; }
        else if (ctrl && e.Key == Key.P && Results.SelectedItem is ClipRow cr) { TogglePin(cr.Item); e.Handled = true; }
        else if (Keyboard.FocusedElement is ListBoxItem && Results.IsKeyboardFocusWithin
            && (e.Key is Key.Enter or Key.Up or Key.Down || ctrl && e.Key is Key.C or Key.V))
        {
            var row = Results.SelectedItem as PopupRow;
            switch (e.Key)
            {
                case Key.Enter: ActivateRow(row, plainText: false); break;
                case Key.Up: MoveSelection(-1); break;
                case Key.Down: MoveSelection(1); break;
                case Key.C when ctrl: CopyOnly(row); break;
                case Key.V when ctrl && Keyboard.Modifiers.HasFlag(ModifierKeys.Shift):
                    ActivateRow(row, plainText: true);
                    break;
                default: return;
            }
            e.Handled = true;
        }
        else if (!Search.IsKeyboardFocused && e.Key is not (Key.Up or Key.Down or Key.Enter or Key.Tab))
        {
            // Typing anywhere goes to the search field.
            Search.Focus();
        }
    }

    private void ResultsDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is DependencyObject source
            && ItemsControl.ContainerFromElement(Results, source) is ListBoxItem { DataContext: PopupRow row }
            && row.Selectable)
            ActivateRow(row, plainText: false);
    }

    private void BackClicked(object sender, RoutedEventArgs e) => DrillOut();

    private void ChangeScope(SnippetCollection? collection, string? selectedKey = null)
    {
        _collection = collection;
        _changingScope = true;
        Search.Text = "";
        _changingScope = false;
        Rebuild(selectedKey: selectedKey);
    }

    private void DrillIn(SnippetCollection collection) => ChangeScope(collection);

    private void DrillOut()
    {
        if (_collection != null) ChangeScope(null, "k" + _collection.Id);
        Search.Focus();
    }

    private void ActivateRow(PopupRow? row, bool plainText)
    {
        switch (row)
        {
            case CollectionRow c: DrillIn(c.Collection); break;
            case SnippetRow s:
                _host.Paster.PasteText(s.Snippet.Content, _controller.TargetWindow, new WindowInteropHelper(this).Handle);
                HidePopup(restoreFocus: false);
                break;
            case ClipRow c:
                if (RefetchClip(c.Item.Id) is not { } item) return;
                _host.Paster.Paste(item, _controller.TargetWindow, new WindowInteropHelper(this).Handle, plainText);
                HidePopup(restoreFocus: false);
                break;
        }
    }

    private void CopyOnly(PopupRow? row)
    {
        switch (row)
        {
            case SnippetRow s:
                _host.Paster.PasteText(s.Snippet.Content, _controller.TargetWindow, pasteIntoTarget: false);
                HidePopup();
                break;
            case ClipRow c:
                if (RefetchClip(c.Item.Id) is not { } item) return;
                _host.Paster.Paste(item, _controller.TargetWindow, pasteIntoTarget: false);
                HidePopup();
                break;
        }
    }

    private ClipItem? RefetchClip(long id)
    {
        var clip = _host.Clips.GetForPopup(id, HistoryCutoffs);
        if (clip == null) Rebuild(keepSelection: true);
        return clip;
    }

    // MARK: - Preview

    private void ResultsSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (Results.SelectedItem is PopupRow { Selectable: false })
        {
            MoveSelection(1);
            return;
        }
        UpdatePreview(Results.SelectedItem as PopupRow);
    }

    private void UpdatePreview(PopupRow? row)
    {
        CancelPreview();
        PreviewHost.Children.Clear();
        PinButton.Visibility = StarButton.Visibility = DeleteButton.Visibility = Visibility.Collapsed;
        Meta.Text = "";
        var returnAction = row is CollectionRow ? "Open" : Settings.AutoPasteEnabled ? "Paste" : "Copy";
        Shortcuts.Text = $"↑↓ Select    Enter {returnAction}    Ctrl+C Copy    Ctrl+Shift+V Plain text    Esc Close";
        if (_filterExpired)
            Shortcuts.Text += "\nExpired clips are hidden because cleanup failed. Check your archive folder.";
        switch (row)
        {
            case ClipRow c:
                var cutoffs = HistoryCutoffs;
                _ = LoadPreviewAsync(() => _host.Clips.GetForPopup(c.Item.Id, cutoffs), ShowClipPreview);
                break;
            case SnippetRow s:
                PreviewHost.Children.Add(TextPreview(s.Snippet.Content));
                Meta.Text = string.IsNullOrEmpty(s.Snippet.Keyword) ? s.Snippet.Name : $"{s.Snippet.Name} · keyword {s.Snippet.Keyword}";
                break;
            case CollectionRow c:
                Meta.Text = $"{c.Collection.Name} · Enter or → to open";
                _ = LoadPreviewAsync(() => _host.Snippets.SnippetNames(c.Collection.Id), names =>
                    PreviewHost.Children.Add(TextPreview(string.Join("\n", names.Select(name => "• " + name)))));
                break;
        }
    }

    private void CancelPreview()
    {
        _previewRequest?.Cancel();
        _previewRequest = null;
    }

    private async Task LoadPreviewAsync<T>(Func<T> read, Action<T> show)
    {
        using var request = new CancellationTokenSource();
        _previewRequest = request;
        var token = request.Token;
        try
        {
            var preview = await Task.Run(read, token);
            token.ThrowIfCancellationRequested();
            show(preview);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception ex)
        {
            if (token.IsCancellationRequested) return;
            AppHost.Log($"popup preview: {ex.GetType().Name}");
            PreviewHost.Children.Add(TextPreview("Preview unavailable."));
        }
        finally
        {
            if (_previewRequest == request) _previewRequest = null;
        }
    }

    private void ShowClipPreview(ClipItem? item)
    {
        if (item == null) return;
        PinButton.Visibility = DeleteButton.Visibility = Visibility.Visible;
        StarButton.Visibility = item.Kind == ClipKind.Text ? Visibility.Visible : Visibility.Collapsed;
        PinButton.ToolTip = item.Pinned ? "Unpin (Ctrl+P)" : "Pin (Ctrl+P)";
        PinButton.Opacity = item.Pinned ? 1 : 0.75;
        PreviewHost.Children.Add(PreviewFor(item));
        var size = item.Kind == ClipKind.Text ? $" · {item.TextContent?.Length ?? 0:N0} characters" : "";
        Meta.Text = $"{(string.IsNullOrEmpty(item.SourceApp) ? "" : item.SourceApp + " · ")}{item.CreatedAt:g}{size}";
    }

    private UIElement PreviewFor(ClipItem item)
    {
        switch (item.Kind)
        {
            case ClipKind.Image when item.ImagePath != null:
                try
                {
                    var bmp = new BitmapImage();
                    bmp.BeginInit();
                    bmp.CacheOption = BitmapCacheOption.OnLoad;
                    bmp.DecodePixelWidth = Math.Min(item.ImageWidth ?? 900, 900);
                    bmp.UriSource = new Uri(_host.Clips.Resolve(item.ImagePath));
                    bmp.EndInit();
                    return new Image { Source = bmp, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly, VerticalAlignment = VerticalAlignment.Top };
                }
                catch { return TextPreview("(image file missing)"); }
            case ClipKind.File:
                return TextPreview(item.TextContent ?? "");
            default:
                if (!Settings.PlainTextPreview && item.RichTextPath is { } rp && rp.EndsWith(".rtf", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        var box = new RichTextBox { IsReadOnly = true, BorderThickness = new Thickness(0), Background = Brushes.White, Foreground = Brushes.Black, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
                        using var fs = File.OpenRead(_host.Clips.Resolve(rp));
                        new TextRange(box.Document.ContentStart, box.Document.ContentEnd).Load(fs, DataFormats.Rtf);
                        return box;
                    }
                    catch { /* fall through to plain */ }
                }
                return TextPreview(item.TextContent ?? "");
        }
    }

    private UIElement TextPreview(string text) => new TextBox
    {
        Text = text.Length > 200_000 ? text[..200_000] + "\n…" : text,
        IsReadOnly = true,
        TextWrapping = TextWrapping.Wrap,
        BorderThickness = new Thickness(0),
        Background = Brushes.Transparent,
        Foreground = (Brush)Resources["PopupForeground"],
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        VerticalContentAlignment = VerticalAlignment.Top,
        Padding = new Thickness(0),
        FontSize = 13,
    };

    // MARK: - Actions

    private void TogglePin(ClipItem item)
    {
        var fresh = RefetchClip(item.Id);
        if (fresh == null) return;
        _host.Clips.SetPinned(fresh.Id, !fresh.Pinned);
        Rebuild(keepSelection: true);
    }

    private void PinClicked(object sender, RoutedEventArgs e)
    {
        if (Results.SelectedItem is ClipRow c) TogglePin(c.Item);
        Search.Focus();
    }

    private void DeleteClicked(object sender, RoutedEventArgs e)
    {
        if (Results.SelectedItem is not ClipRow c) return;
        DeleteClip(c.Item.Id, Results.SelectedIndex);
        Search.Focus();
    }

    private void DeleteClip(long id, int? preferredIndex = null)
    {
        if (_filterExpired && RefetchClip(id) == null) return;
        _host.Clips.Delete(id);
        Rebuild(preferredIndex: preferredIndex);
    }

    private void StarClicked(object sender, RoutedEventArgs e)
    {
        if (Results.SelectedItem is ClipRow { Item.Kind: ClipKind.Text } c) SaveAsSnippet(c.Item.Id, null);
        Search.Focus();
    }

    private void SaveAsSnippet(long itemId, long? collectionId)
    {
        var item = RefetchClip(itemId);
        if (item?.TextContent == null) return;
        _modal = true;
        try
        {
            var prompt = new SnippetNamePrompt(_host, item.TextContent, collectionId) { Owner = this };
            prompt.ShowDialog();
        }
        finally
        {
            _modal = false;
            Activate();
            Search.Focus();
        }
    }

    private void ResultsRightClick(object sender, MouseButtonEventArgs e)
    {
        if (e.OriginalSource is not DependencyObject d) return;
        var container = ItemsControl.ContainerFromElement(Results, d) as ListBoxItem;
        if (container?.DataContext is not PopupRow row || !row.Selectable) return;
        Results.SelectedItem = row;
        var menu = new ContextMenu();
        void Add(string header, Action act, string? gesture = null)
        {
            var mi = new MenuItem { Header = header, InputGestureText = gesture ?? "" };
            mi.Click += (_, _) => act();
            menu.Items.Add(mi);
        }
        switch (row)
        {
            case ClipRow c:
                Add("Paste", () => ActivateRow(c, false), "Enter");
                if (c.Item.Kind == ClipKind.Text) Add("Paste as Plain Text", () => ActivateRow(c, true), "Ctrl+Shift+V");
                Add("Copy", () => CopyOnly(c), "Ctrl+C");
                menu.Items.Add(new Separator());
                Add(c.Item.Pinned ? "Unpin" : "Pin", () => TogglePin(c.Item), "Ctrl+P");
                if (c.Item.Kind == ClipKind.Text)
                {
                    var add = new MenuItem { Header = "Add to Collection" };
                    foreach (var col in _host.Snippets.Collections())
                    {
                        var mi = new MenuItem { Header = col.Name };
                        var id = col.Id;
                        mi.Click += (_, _) => SaveAsSnippet(c.Item.Id, id);
                        add.Items.Add(mi);
                    }
                    if (add.Items.Count > 0) add.Items.Add(new Separator());
                    var nc = new MenuItem { Header = "New Collection…" };
                    nc.Click += (_, _) => SaveAsSnippet(c.Item.Id, -1);
                    add.Items.Add(nc);
                    menu.Items.Add(add);
                }
                menu.Items.Add(new Separator());
                Add("Delete", () => DeleteClip(c.Item.Id));
                break;
            case SnippetRow s:
                Add("Paste", () => ActivateRow(s, false), "Enter");
                Add("Copy", () => CopyOnly(s), "Ctrl+C");
                Add("Edit in Snippets Manager…", () => { HidePopup(restoreFocus: false); _host.OpenSnippetsManager(); });
                break;
            case CollectionRow c:
                Add("Open", () => DrillIn(c.Collection), "Enter");
                break;
        }
        _modal = true;
        menu.Closed += (_, _) => { _modal = false; };
        menu.IsOpen = true;
        e.Handled = true;
    }

    private void SettingsClicked(object sender, RoutedEventArgs e)
    {
        HidePopup(restoreFocus: false);
        _host.OpenSettings("clipboard");
    }

    private void ManagerClicked(object sender, RoutedEventArgs e)
    {
        HidePopup(restoreFocus: false);
        _host.OpenSnippetsManager();
    }
}

using System;
using System.Diagnostics;
using System.Linq;
using System.Media;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Threading;
using Mukker.App.Clipboard;
using Mukker.App.Interop;
using Mukker.Core.Clipboard;
using Mukker.Core.Settings;
using Mukker.Core.Storage;
using Mukker.Core.Translate;

namespace Mukker.App.Translate;

/// <summary>Reads text through UI Automation, bound to the foreground process at the request.</summary>
internal static class SelectionReader
{
    public readonly record struct Source(IntPtr Window, int ProcessId, bool IsChromium)
    {
        public bool IsForeground => Native.GetForegroundWindow() == Window && Native.ProcessIdOf(Window) == ProcessId;
    }

    public abstract record Outcome
    {
        public sealed record Found(string Text) : Outcome;
        public sealed record NothingSelected : Outcome;
        public sealed record Unavailable(string Reason) : Outcome;
        public sealed record Waking(Source Source) : Outcome;
    }

    private static readonly TimeSpan Budget = TimeSpan.FromMilliseconds(500);
    private readonly record struct Probe(bool Answered, int ProcessId, bool SupportsSelection, string? Text);

    private static Probe ProbeFocused(int sourceProcess)
    {
        try
        {
            var element = AutomationElement.FocusedElement;
            if (element == null) return new Probe(true, 0, false, null);
            var pid = element.Current.ProcessId;
            if (pid != sourceProcess) return new Probe(true, pid, false, null);
            if (element.Current.IsPassword) return default;
            if (element.TryGetCurrentPattern(TextPattern.Pattern, out var pattern) && pattern is TextPattern textPattern
                && textPattern.SupportedTextSelection != SupportedTextSelection.None)
            {
                var ranges = textPattern.GetSelection();
                if (ranges == null) return default;
                var text = string.Concat(ranges.Select(range => range.GetText(-1)));
                return new Probe(true, pid, true, string.IsNullOrWhiteSpace(text) ? null : text);
            }
            return new Probe(true, pid, false, null);
        }
        catch { return default; }
    }

    public static Outcome Read(IntPtr foreground, ClipboardSettings settings)
    {
        var processId = Native.ProcessIdOf(foreground);
        if (processId <= 0 || processId == Environment.ProcessId)
            return new Outcome.Unavailable("The focused app could not be identified.");
        var processName = Native.ProcessNameOfWindow(foreground);
        if (processName == null) return new Outcome.Unavailable("The focused app could not be identified.");
        if (CapturePolicy.IsIgnoredApp(processName, settings))
            return new Outcome.Unavailable("The focused app is excluded from clipboard capture.");

        var source = new Source(foreground, processId,
            Native.ClassNameOf(foreground).StartsWith("Chrome_WidgetWin_", StringComparison.Ordinal));
        var task = Task.Run(() => ProbeFocused(source.ProcessId));
        return task.Wait(Budget)
            ? Resolve(source, task.Result)
            : new Outcome.Unavailable("Reading the selection timed out.");
    }

    public static async Task<Outcome> PollAsync(Source source, ClipboardSettings settings)
    {
        if (!source.IsForeground) return new Outcome.Unavailable("Focus changed while reading the selection.");
        var processName = Native.ProcessNameOfWindow(source.Window);
        if (processName == null) return new Outcome.Unavailable("The focused app could not be identified.");
        if (CapturePolicy.IsIgnoredApp(processName, settings))
            return new Outcome.Unavailable("The focused app is excluded from clipboard capture.");
        var task = Task.Run(() => ProbeFocused(source.ProcessId));
        return await Task.WhenAny(task, Task.Delay(Budget)) == task
            ? Resolve(source, await task)
            : new Outcome.Unavailable("Reading the selection timed out.");
    }

    private static Outcome Resolve(Source source, Probe probe)
    {
        var sourceStillFocused = source.IsForeground;
        return SelectionProbe.Classify(source.ProcessId, probe.ProcessId, sourceStillFocused,
            probe.Answered, probe.SupportsSelection, probe.Text != null, source.IsChromium) switch
        {
            SelectionProbeResult.Selected => new Outcome.Found(probe.Text!),
            SelectionProbeResult.ConfirmedEmpty => new Outcome.NothingSelected(),
            SelectionProbeResult.Pending => new Outcome.Waking(source),
            _ => new Outcome.Unavailable(sourceStillFocused
                ? "The focused app did not expose a selection."
                : "Focus changed while reading the selection."),
        };
    }
}

internal abstract record PanelState(TranslationLanguage Language)
{
    /// <summary>Waiting for a Chromium app to build its accessibility tree ("Reading the selection…").</summary>
    public sealed record Reading(TranslationLanguage Language) : PanelState(Language);
    public sealed record LoadingHistory(TranslationLanguage Language) : PanelState(Language);
    public sealed record HistoryApproval(TranslationLanguage Language, TranslationLanguage? Requested, string Reason) : PanelState(Language);
    public sealed record ProviderApproval(TranslationLanguage Language, string Source, TranslationBackend Backend,
        bool CopySelection) : PanelState(Language);
    public sealed record Translating(TranslationLanguage Language, string Source) : PanelState(Language);
    public sealed record Done(TranslationLanguage Language, string Source, string Result) : PanelState(Language);
    public sealed record Failed(TranslationLanguage Language, string Source, string Message) : PanelState(Language);

    /// <summary>The text that was sent ("" while reading, or for a failure with nothing to send).</summary>
    public string SentText => this switch
    {
        ProviderApproval a => a.Source,
        Translating t => t.Source,
        Done d => d.Source,
        Failed f => f.Source,
        _ => "",
    };

    public bool IsBusy => this is Reading or LoadingHistory or Translating;
    public bool NeedsApproval => this is HistoryApproval or ProviderApproval;
}

/// <summary>
/// Owns the translate panel. It opens at once on the hotkey (the answer takes seconds) and closes on Esc,
/// Ctrl+W, Close or the same language's hotkey — except that Esc and the hotkeys leave it up while the source
/// field holds text the user typed and hasn't translated yet (<see cref="IsDraftEdited"/>).
/// </summary>
internal sealed class TranslationController
{
    /// <summary>How long a just-woken Chromium app gets to build its tree, and how often it is asked meanwhile.</summary>
    private static readonly TimeSpan SelectionWakeTimeout = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan SelectionPollInterval = TimeSpan.FromMilliseconds(150);

    private readonly AppHost _host;
    private TranslationPanel? _panel;
    private CancellationTokenSource? _cts;
    private DispatcherTimer? _selectionPoll;
    private int _generation;
    private DateTime _lastRequest = DateTime.MinValue;
    private (IntPtr Window, int ProcessId) _previous;

    public PanelState? State { get; private set; }
    public TranslationOrigin Origin { get; private set; }

    /// <summary>
    /// The panel's editable source field. Reset to the source by every request; anything typed or pasted into it
    /// differs from <see cref="PanelState.SentText"/> until translated.
    /// </summary>
    public string Draft { get; set; } = "";

    public bool IsDraftEdited => Draft != (State?.SentText ?? "");

    public TranslationController(AppHost host)
    {
        _host = host;
        _host.Settings.Changed += (_, _) => Application.Current?.Dispatcher.BeginInvoke(() => _panel?.ApplySettings());
    }

    /// <summary>Whether the last hotkey/menu request was the default-language one, so pressing it again closes the panel.</summary>
    private bool _lastRequestWasAuto;

    /// <summary>
    /// Translates the selection or the newest history text. A null <paramref name="language"/> is the default-language
    /// shortcut: the target follows the source's detected language (<see cref="TranslationSettings.TargetForText"/>),
    /// resolved once the text is known.
    /// </summary>
    public void Request(TranslationLanguage? language)
    {
        var now = DateTime.UtcNow;
        if ((now - _lastRequest).TotalMilliseconds < 200) return; // debounce key repeat
        _lastRequest = now;
        var wasAuto = _lastRequestWasAuto;
        _lastRequestWasAuto = language == null;

        if (_panel is { IsVisible: true } panel)
        {
            // Typed text wins over everything: the hotkey translates it.
            if (IsDraftEdited)
            {
                TranslateDraft(language);
                return;
            }
            if (language == null ? wasAuto : State?.Language == language)
            {
                Close();
                return;
            }
            // With the panel focused there is no selection elsewhere to read, and history's newest entry is by
            // now the translation itself — so the other language's hotkey re-sends what is shown.
            if (panel.IsForeground)
            {
                TranslateDraft(language);
                return;
            }
        }

        // Read the selection before the panel takes focus away from it.
        var fg = Native.GetForegroundWindow();
        _previous = Native.IsOwnWindow(fg) ? default : (fg, Native.ProcessIdOf(fg));
        HandleSelection(SelectionReader.Read(fg, _host.Settings.Current.Clipboard), language);
    }

    private void HandleSelection(SelectionReader.Outcome outcome, TranslationLanguage? language)
    {
        switch (outcome)
        {
            case SelectionReader.Outcome.Found found:
                TranslateSource(language, found.Text, null);
                break;
            case SelectionReader.Outcome.NothingSelected:
                _ = TranslateLatestAsync(language);
                break;
            case SelectionReader.Outcome.Waking waiting:
                AwaitSelection(waiting.Source, language);
                break;
            case SelectionReader.Outcome.Unavailable unavailable:
                Cancel();
                Origin = TranslationOrigin.Selection;
                Draft = "";
                SetState(new PanelState.HistoryApproval(language ?? FallbackTarget, language, unavailable.Reason));
                break;
        }
    }

    private void AwaitSelection(SelectionReader.Source source, TranslationLanguage? language)
    {
        Cancel();
        var gen = _generation;
        Origin = TranslationOrigin.Selection;
        Draft = "";
        SetState(new PanelState.Reading(language ?? FallbackTarget), activate: false);
        var elapsed = Stopwatch.StartNew();
        var busy = false;
        var timer = _selectionPoll = new DispatcherTimer { Interval = SelectionPollInterval };
        timer.Tick += async (_, _) =>
        {
            if (busy) return;
            if (gen != _generation)
            {
                timer.Stop();
                return;
            }
            busy = true;
            var outcome = await SelectionReader.PollAsync(source, _host.Settings.Current.Clipboard);
            busy = false;
            if (gen != _generation) return;
            if (outcome is SelectionReader.Outcome.Waking)
            {
                if (elapsed.Elapsed < SelectionWakeTimeout) return;
                outcome = new SelectionReader.Outcome.Unavailable("Reading the selection timed out.");
            }
            timer.Stop();
            _selectionPoll = null;
            HandleSelection(outcome, language);
        };
        timer.Start();
    }

    /// <summary>The default-language target before the source text is known.</summary>
    private TranslationLanguage FallbackTarget => _host.Settings.Current.Translation.TargetFromOther;

    private TranslationLanguage TargetFor(TranslationLanguage? requested, string text) =>
        requested ?? _host.Settings.Current.Translation.TargetForText(text);

    private async Task TranslateLatestAsync(TranslationLanguage? requested)
    {
        Cancel();
        var gen = _generation;
        var sequence = Native.GetClipboardSequenceNumber();
        Origin = TranslationOrigin.History;
        Draft = "";
        SetState(new PanelState.LoadingHistory(requested ?? FallbackTarget));
        // Let any queued capture for the current clipboard change reach history
        // before selecting a row. The sequence can advance or be skipped.
        for (var attempt = 0; attempt < 20 && gen == _generation
            && sequence == Native.GetClipboardSequenceNumber() && _host.Monitor.ProcessedSequence != sequence; attempt++)
            await Task.Delay(25);
        if (gen != _generation) return;
        try
        {
            ClipItem? latest = null;
            await _host.Monitor.Enqueue(() => latest = _host.Clips.NewestText());
            if (gen == _generation) TranslateSource(requested, null, latest);
        }
        catch (Exception)
        {
            if (gen == _generation)
                Fail("Couldn’t read clipboard history.", requested ?? FallbackTarget, TranslationOrigin.History);
        }
    }

    private void TranslateSource(TranslationLanguage? requested, string? selection, ClipItem? newest)
    {
        var language = requested ?? FallbackTarget;
        var clip = _host.Settings.Current.Clipboard;
        switch (SourceDecision.Decide(selection, newest, clip.CharacterLimit))
        {
            case SourceDecision.FromSelection s:
                AppHost.Log("translate source: selection");
                Translate(s.Text, TargetFor(requested, s.Text), TranslationOrigin.Selection,
                    copySelection: _host.Settings.Current.Translation.CopiesSelection);
                break;
            case SourceDecision.FromHistory h when !ClipText.IsBlank(h.Item.TextContent):
                AppHost.Log("translate source: clipboard history");
                Translate(h.Item.TextContent!, TargetFor(requested, h.Item.TextContent!), TranslationOrigin.History);
                break;
            case SourceDecision.SelectionTooLong t:
                Fail(TranslationErrors.SelectionTooLong(t.Count, t.Limit), language, TranslationOrigin.Selection);
                break;
            default:
                Fail(TranslationErrors.NothingToTranslate, language, TranslationOrigin.History);
                break;
        }
    }

    private void Fail(string message, TranslationLanguage language, TranslationOrigin origin)
    {
        Cancel();
        Origin = origin;
        Draft = "";
        SetState(new PanelState.Failed(language, "", message));
    }

    /// <summary>Translates the panel's source field — edited or not — into <paramref name="language"/>.</summary>
    public void TranslateDraft(TranslationLanguage? language)
    {
        var text = Draft;
        if (State is { NeedsApproval: true } || ClipText.IsBlank(text)) return;
        Translate(text, TargetFor(language, text), IsDraftEdited ? TranslationOrigin.Edited : Origin);
    }

    /// <summary>Ctrl+Enter: the source field again, into the last request's language.</summary>
    public void Submit()
    {
        if (State is { IsBusy: true }) return;
        TranslateDraft(State?.Language ?? TranslationLanguage.English);
    }

    private void Translate(string text, TranslationLanguage language, TranslationOrigin origin, bool copySelection = false)
    {
        Cancel();
        Origin = origin;
        Draft = text;
        var settings = _host.Settings.Current.Translation;
        var backend = settings.Backend;
        if (!settings.HasAcknowledgedProvider(backend))
        {
            SetState(new PanelState.ProviderApproval(language, text, backend, copySelection), backend: backend);
            return;
        }
        StartTranslation(text, language, backend, copySelection);
    }

    public void Approve()
    {
        switch (State)
        {
            case PanelState.HistoryApproval h:
                _ = TranslateLatestAsync(h.Requested);
                break;
            case PanelState.ProviderApproval p:
                StartTranslation(p.Source, p.Language, p.Backend, p.CopySelection, acknowledge: true);
                break;
        }
    }

    private void StartTranslation(string text, TranslationLanguage language, TranslationBackend backend,
        bool copySelection, bool acknowledge = false)
    {
        var settings = _host.Settings.Current.Translation;
        ResolvedExecutable? executable;
        try { executable = new CliLocator().Resolve(backend, settings.PathFor(backend)); }
        catch (Exception)
        {
            SetState(new PanelState.Failed(language, text,
                $"Couldn’t locate the {backend.ExecutableName()} executable. Check its path in Settings."),
                backend: backend);
            return;
        }
        if (executable == null)
        {
            SetState(new PanelState.Failed(language, text, TranslationErrors.NotFound(backend)), backend: backend);
            return;
        }
        if (acknowledge)
        {
            try { _host.Settings.Update(s => s.Translation.AcknowledgeProvider(backend)); }
            catch (Exception)
            {
                SetState(new PanelState.Failed(language, text, "Couldn’t save the translation preference."), backend: backend);
                return;
            }
        }
        var model = settings.ModelFor(backend);
        var copies = settings.CopiesResult;
        var gen = ++_generation;
        var cts = _cts = new CancellationTokenSource();
        if (copySelection) Paster.CopyText(text);
        SetState(new PanelState.Translating(language, text), backend: backend);
        _ = Task.Run(async () =>
        {
            TranslationOutcome outcome;
            try { outcome = await CliRunner.TranslateAsync(backend, executable, model, language, text, cts.Token); }
            catch (OperationCanceledException) { return; }
            catch (Exception e) { outcome = new TranslationOutcome.Failure(e.Message); }
            Application.Current.Dispatcher.Invoke(() =>
            {
                if (gen != _generation) return; // superseded
                switch (outcome)
                {
                    case TranslationOutcome.Success s:
                        AppHost.Log($"translate done: {s.Text.Length} chars");
                        // Deliberately not suppressed: the translation lands in history like any copy.
                        if (copies) Paster.CopyText(s.Text);
                        SetState(new PanelState.Done(language, text, s.Text), backend: backend);
                        break;
                    case TranslationOutcome.Failure f:
                        AppHost.Log("translate failed");
                        SetState(new PanelState.Failed(language, text, f.Message), backend: backend);
                        break;
                }
            });
        });
    }

    private void SetState(PanelState state, bool activate = true, TranslationBackend? backend = null)
    {
        State = state;
        if (_panel == null)
        {
            _panel = new TranslationPanel(this, _host);
            _panel.Closed += (_, _) => _panel = null;
        }
        _panel.Render(state, Origin, backend ?? _host.Settings.Current.Translation.Backend);
        if (!_panel.IsVisible) _panel.ShowPlaced(activate);
        else if (activate) _panel.ActivateIfInactive();
    }

    /// <summary>Esc: closes, unless the source field holds untranslated edits — Ctrl+W or Close discard those.</summary>
    public void Escape()
    {
        if (IsDraftEdited)
        {
            SystemSounds.Beep.Play();
            return;
        }
        Close();
    }

    public void Cancel()
    {
        _generation++;
        _selectionPoll?.Stop();
        _selectionPoll = null;
        try { _cts?.Cancel(); } catch { }
        _cts = null;
    }

    public void Close()
    {
        Cancel();
        _panel?.Close();
        _panel = null;
        State = null;
        Draft = "";
        if (_previous.ProcessId > 0 && Native.IsOwnWindow(Native.GetForegroundWindow())
            && Native.ProcessIdOf(_previous.Window) == _previous.ProcessId)
            Native.ForceForeground(_previous.Window);
        _previous = default;
    }
}

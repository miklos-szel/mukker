namespace Mukker.Core.Clipboard;

public enum PasteResult
{
    Sent,
    Copied,
    FocusChanged,
    ClipboardChanged,
    PasteFailed,
    CopyFailed,
}

public static class PasteReadiness
{
    public static PasteResult? Validate(uint expectedSequence, uint actualSequence, bool focusMatches)
    {
        if (expectedSequence == 0 || expectedSequence != actualSequence) return PasteResult.ClipboardChanged;
        if (!focusMatches) return PasteResult.FocusChanged;
        return null;
    }

    public static string? Notice(this PasteResult result) => result switch
    {
        PasteResult.Sent => null,
        PasteResult.Copied => "Copied to clipboard.",
        PasteResult.FocusChanged => "Focus changed. Copied to clipboard.",
        PasteResult.ClipboardChanged => "Clipboard changed. Paste skipped.",
        PasteResult.PasteFailed => "Paste unavailable. Copied to clipboard.",
        _ => "Couldn’t copy to the clipboard.",
    };
}

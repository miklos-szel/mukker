using Mukker.Core.Clipboard;

namespace Mukker.Core.Tests;

public class PasteReadinessTests
{
    [Fact]
    public void PasteRequiresBothOriginalFocusAndUnchangedClipboard()
    {
        Assert.Null(PasteReadiness.Validate(8, 8, true));
        Assert.Equal(PasteResult.FocusChanged, PasteReadiness.Validate(8, 8, false));
        Assert.Equal(PasteResult.ClipboardChanged, PasteReadiness.Validate(8, 9, true));
        Assert.Equal(PasteResult.ClipboardChanged, PasteReadiness.Validate(0, 0, true));
    }
}

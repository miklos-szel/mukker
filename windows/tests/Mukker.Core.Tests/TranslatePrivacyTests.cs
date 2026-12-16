using System.Text.Json;
using Mukker.Core.Settings;
using Mukker.Core.Translate;

namespace Mukker.Core.Tests;

public class TranslatePrivacyTests
{
    [Theory]
    [InlineData(11, true, true, true, true, true, SelectionProbeResult.Selected)]
    [InlineData(11, true, true, true, false, true, SelectionProbeResult.ConfirmedEmpty)]
    [InlineData(12, true, true, true, true, true, SelectionProbeResult.Unavailable)]
    [InlineData(12, true, true, true, false, true, SelectionProbeResult.Unavailable)]
    [InlineData(11, false, true, true, true, true, SelectionProbeResult.Unavailable)]
    [InlineData(11, true, false, false, false, true, SelectionProbeResult.Unavailable)]
    [InlineData(11, true, true, false, false, true, SelectionProbeResult.Pending)]
    [InlineData(11, true, true, false, false, false, SelectionProbeResult.Unavailable)]
    public void SelectionMustBeConfirmedByOriginalProcess(int focusedProcess, bool sourceStillFocused,
        bool answered, bool textSelectionSupported, bool hasText, bool mayBeBuildingTree, SelectionProbeResult expected)
    {
        Assert.Equal(expected, SelectionProbe.Classify(11, focusedProcess, sourceStillFocused,
            answered, textSelectionSupported, hasText, mayBeBuildingTree));
    }

    [Fact]
    public void ProviderAcknowledgmentsAreIndependentAndPersisted()
    {
        var settings = new TranslationSettings();
        Assert.False(settings.HasAcknowledgedProvider(TranslationBackend.Codex));
        Assert.False(settings.HasAcknowledgedProvider(TranslationBackend.Claude));
        settings.AcknowledgeProvider(TranslationBackend.Codex);

        var reloaded = JsonSerializer.Deserialize<TranslationSettings>(JsonSerializer.Serialize(settings))!;
        Assert.True(reloaded.HasAcknowledgedProvider(TranslationBackend.Codex));
        Assert.False(reloaded.HasAcknowledgedProvider(TranslationBackend.Claude));
        reloaded.AcknowledgeProvider(TranslationBackend.Claude);
        Assert.True(reloaded.HasAcknowledgedProvider(TranslationBackend.Codex));
        Assert.True(reloaded.HasAcknowledgedProvider(TranslationBackend.Claude));
    }
}

using Mukker.Core.Clipboard;
using Mukker.Core.Settings;
using Mukker.Core.Storage;

namespace Mukker.Core.Tests;

public sealed class FastAppendStorageTests : IDisposable
{
    private readonly string _directory = Path.Combine(Path.GetTempPath(), "mukker-append-" + Guid.NewGuid().ToString("N"));
    private readonly Database _database = Database.InMemory();
    private readonly ClipboardRepository _repository;

    public FastAppendStorageTests()
    {
        _repository = new ClipboardRepository(_database, _directory);
    }

    [Fact]
    public void CommitPublishesUpdatedTextTimestampAndFormattingTogether()
    {
        var target = Insert("first", 0, "target.rtf");
        var fragment = Insert("second", 1, "fragment.rtf");
        var usedAt = target.CreatedAt.AddSeconds(3);
        var notifications = 0;
        _repository.Changed += (_, _) =>
        {
            notifications++;
            var merged = Assert.IsType<ClipItem>(_repository.Get(target.Id));
            Assert.Equal("first second", merged.TextContent);
            Assert.Equal(ClipText.Sha256("first second"), merged.ContentHash);
            Assert.Equal(ClipText.Preview("first second"), merged.PreviewText);
            Assert.Equal(usedAt, merged.LastUsedAt?.ToUniversalTime());
            Assert.Null(merged.RichTextPath);
            Assert.False(File.Exists(_repository.Resolve("target.rtf")));
            Assert.Equal("second", _repository.Get(fragment.Id)?.TextContent);
            Assert.True(File.Exists(_repository.Resolve("fragment.rtf")));
        };

        Assert.True(_repository.TryMergeText(target, fragment, "first second", usedAt));
        Assert.Equal(1, notifications);
    }

    [Fact]
    public void RetentionRemovingTargetLeavesRecentFragmentUnchanged()
    {
        var target = Insert("first", 0);
        var fragment = Insert("second", 1);
        _repository.TrimTo(1);
        var notifications = 0;
        _repository.Changed += (_, _) => notifications++;

        Assert.False(_repository.TryMergeText(target, fragment, "first second", fragment.CreatedAt));
        var remaining = Assert.Single(_repository.NewestTexts(2));
        Assert.Equal(fragment.Id, remaining.Id);
        Assert.Equal("second", remaining.TextContent);
        Assert.Null(remaining.LastUsedAt);
        Assert.Equal(0, notifications);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void EditingEitherExpectedRowRejectsMerge(bool editTarget)
    {
        var target = Insert("first", 0);
        var fragment = Insert("second", 1);
        _repository.UpdateText(editTarget ? target.Id : fragment.Id, "edited", ClipText.Sha256("edited"));

        Assert.False(_repository.TryMergeText(target, fragment, "first second", fragment.CreatedAt));
        Assert.Equal(editTarget ? "edited" : "first", _repository.Get(target.Id)?.TextContent);
        Assert.Equal(editTarget ? "second" : "edited", _repository.Get(fragment.Id)?.TextContent);
    }

    [Fact]
    public void NewerCopyInvalidatesExpectedPairEvenWhenBothRowsStillExist()
    {
        var target = Insert("first", 0);
        var fragment = Insert("second", 1);
        var later = Insert("third", 2);

        Assert.False(_repository.TryMergeText(target, fragment, "first second", later.CreatedAt));
        Assert.Equal(new[] { "third", "second", "first" }, _repository.NewestTexts(3).Select(item => item.TextContent));
    }

    private ClipItem Insert(string text, int seconds, string? richTextPath = null)
    {
        if (richTextPath != null)
        {
            Directory.CreateDirectory(_directory);
            File.WriteAllText(_repository.Resolve(richTextPath), "formatting");
        }
        return _repository.InsertOrTouch(new ClipItem
        {
            Kind = ClipKind.Text,
            TextContent = text,
            PreviewText = ClipText.Preview(text),
            ContentHash = ClipText.Sha256(text),
            CreatedAt = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(seconds),
            RichTextPath = richTextPath,
        }, false).Item;
    }

    public void Dispose()
    {
        _database.Dispose();
        if (Directory.Exists(_directory)) Directory.Delete(_directory, true);
    }
}

using Mukker.Core.Settings;
using Mukker.Core.Storage;

namespace Mukker.Core.Tests;

public sealed class PopupSearchTests
{
    [Fact]
    public void FullHistoryPagingKeepsOrderAndFindsTextBeyondThePreview()
    {
        using var db = Database.InMemory();
        var repo = new ClipboardRepository(db, Path.GetTempPath());
        var date = new DateTime(2026, 1, 1);
        var longText = new string('é', 2000) + " Straße needle";
        long Insert(string text, string hash) => repo.InsertOrTouch(new ClipItem
        {
            Kind = ClipKind.Text, TextContent = text, PreviewText = hash, ContentHash = hash, CreatedAt = date,
        }, false).Item.Id;

        var oldest = Insert(longText, "oldest");
        var pinned = Insert("old pinned", "pinned");
        repo.SetPinned(pinned, true);
        for (int i = 0; i < 510; i++) Insert($"ordinary clip {i}", $"hash-{i}");

        var firstPage = repo.PopupPage("", null, 50);
        var ids = firstPage.Items.Select(item => item.Id).ToList();
        Assert.Equal(pinned, ids[0]);
        Assert.True(firstPage.HasMore);
        var page = firstPage;
        while (page.HasMore && ids.Count <= 512)
        {
            page = repo.PopupPage("", ids[^1], 50);
            ids.AddRange(page.Items.Select(item => item.Id));
        }
        Assert.Equal(512, ids.Count);
        Assert.Equal(oldest, ids[^1]);
        Assert.Equal(ids.Count, ids.Distinct().Count());
        Assert.False(page.HasMore);

        var match = Assert.Single(repo.PopupPage("STRAßE NEEDLE", null, 50).Items);
        Assert.Equal(oldest, match.Id);
        Assert.Null(match.TextContent);
        Assert.Equal(longText, repo.Get(match.Id)?.TextContent);
        Assert.Empty(repo.PopupPage("STRASSE NEEDLE", null, 50).Items);
        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        Assert.Throws<OperationCanceledException>(() => repo.PopupPage("needle", null, 50, cancelled.Token));
    }

    [Fact]
    public void CollectionsIncludeEmptyCountsAndSnippetSearchUsesOnlyNameAndKeyword()
    {
        using var db = Database.InMemory();
        var repo = new SnippetRepository(db);
        var empty = repo.CreateCollection("Empty");
        var a = repo.CreateCollection("A");
        var b = repo.CreateCollection("B");
        var titleMatch = repo.AddSnippet(a.Id, "Needle title", "Clipboard replacement");
        var keywordMatch = repo.AddSnippet(b.Id, "Different title", "Clipboard replacement", keyword: "NEEDLE");
        repo.AddSnippet(b.Id, "Unrelated", "needle in body");

        Assert.Equal(new[] { (a.Id, 1), (b.Id, 2), (empty.Id, 0) },
            repo.CollectionsWithSnippetCounts().Select(row => (row.Collection.Id, row.Count)));
        Assert.Equal(new[] { keywordMatch.Id, titleMatch.Id },
            repo.SearchByName("nEEdle").Select(s => s.Id));
        Assert.Equal(titleMatch.Id, Assert.Single(repo.SearchByName("needle", a.Id)).Id);
    }
}

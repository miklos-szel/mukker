using Mukker.Core.Clipboard;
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
        Assert.NotNull(firstPage.NextCursor);
        var page = firstPage;
        while (page.NextCursor is { } cursor && ids.Count < 512)
        {
            page = repo.PopupPage("", cursor, 50);
            ids.AddRange(page.Items.Select(item => item.Id));
        }
        Assert.Equal(512, ids.Count);
        Assert.Equal(oldest, ids[^1]);
        Assert.Equal(ids.Count, ids.Distinct().Count());
        Assert.Null(page.NextCursor);

        var match = Assert.Single(repo.PopupPage("STRAßE NEEDLE", null, 50).Items);
        Assert.Equal(oldest, match.Id);
        Assert.Null(match.TextContent);
        Assert.Equal(longText, repo.Get(match.Id)?.TextContent);
        Assert.Empty(repo.PopupPage("STRASSE NEEDLE", null, 50).Items);
        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        Assert.Throws<OperationCanceledException>(() => repo.PopupPage("needle", null, 50, cancelled.Token));
    }

    [Theory]
    [InlineData(false, "")]
    [InlineData(true, "needle")]
    public void ContinuesFromObservedBoundaryWhenOriginalRowChanges(bool move, string query)
    {
        using var db = Database.InMemory();
        var repo = new ClipboardRepository(db, Path.GetTempPath());
        var date = new DateTime(2026, 1, 1);
        long Insert(string text, int minutes, bool pinned = false) => repo.InsertOrTouch(new ClipItem
        {
            Kind = ClipKind.Text, TextContent = "needle " + text, PreviewText = text,
            ContentHash = text, CreatedAt = date.AddMinutes(minutes), Pinned = pinned,
        }, false).Item.Id;

        var oldest = Insert("oldest", 0);
        var boundary = Insert("boundary", 1);
        var newest = Insert("newest", 2);
        var pinned = Insert("pinned", -1, true);
        var first = repo.PopupPage(query, null, 3);
        Assert.Equal(new[] { pinned, newest, boundary }, first.Items.Select(item => item.Id));
        Assert.NotNull(first.NextCursor);

        if (move) repo.Touch(boundary, date.AddMinutes(3));
        else repo.Delete(boundary);

        var next = repo.PopupPage(query, first.NextCursor, 3);
        Assert.Equal(oldest, Assert.Single(next.Items).Id);
        Assert.Null(next.NextCursor);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void PopupContinuationSeeksHistoryIndexWithoutSorting(bool searching)
    {
        using var db = Database.InMemory();
        var details = new List<string>();
        db.Read("EXPLAIN QUERY PLAN " + ClipboardRepository.PopupHistorySql(bounded: true, searching: searching), p =>
        {
            p.AddWithValue("$pinned", false);
            p.AddWithValue("$timestamp", 100.0);
            p.AddWithValue("$after", 2);
            p.AddWithValue("$limit", 32);
        }, row => details.Add(row.GetString(3)));
        var plan = string.Join("\n", details);
        Assert.Contains("SEARCH", plan);
        Assert.Contains("idx_clip_order", plan);
        Assert.Contains("<expr><", plan);
        Assert.DoesNotContain("TEMP B-TREE", plan);
    }

    [Fact]
    public void FailedArchiveCanBeHiddenFromBothPagesAndFullClipReads()
    {
        using var db = Database.InMemory();
        var repo = new ClipboardRepository(db, Path.GetTempPath());
        var now = new DateTime(2026, 1, 10, 12, 0, 0, DateTimeKind.Utc);
        var archiveFile = Path.GetTempFileName();
        try
        {
            var settings = new ClipboardSettings
            {
                TextRetention = Retention.Day, ImageRetention = Retention.Week, FileRetention = Retention.Forever,
                ForeverHistoryEnabled = true, ForeverHistoryDirectory = archiveFile,
            };
            long Insert(string label, ClipKind kind, int daysOld, bool pinned = false) => repo.InsertOrTouch(new ClipItem
            {
                Kind = kind, TextContent = kind == ClipKind.Image ? null : label,
                PreviewText = label, ContentHash = label, CreatedAt = now.AddDays(-daysOld), Pinned = pinned,
            }, false).Item.Id;

            var expiredText = Insert("needle expired text", ClipKind.Text, 2);
            var expiredImage = Insert("needle expired image", ClipKind.Image, 8);
            var pinnedText = Insert("needle pinned", ClipKind.Text, 30, pinned: true);
            var touchedText = Insert("needle touched", ClipKind.Text, 6);
            repo.Touch(touchedText, now);
            var atCutoff = Insert("needle at cutoff", ClipKind.Text, 1);
            var freshImage = Insert("needle fresh image", ClipKind.Image, 3);
            var foreverFile = Insert("needle forever file", ClipKind.File, 90);

            Assert.ThrowsAny<IOException>(() => new RetentionService(repo, () => settings).Sweep(now));
            Assert.NotNull(repo.Get(expiredText));
            Assert.NotNull(repo.Get(expiredImage));

            var cutoffs = new ClipboardRepository.PopupHistoryCutoffs(settings, now);
            foreach (var query in new[] { "", "needle" })
            {
                var first = repo.PopupPage(query, null, 2, cutoffs: cutoffs);
                Assert.Equal(new[] { pinnedText, touchedText }, first.Items.Select(clip => clip.Id));
                Assert.NotNull(first.NextCursor);
                var next = repo.PopupPage(query, first.NextCursor, 3, cutoffs: cutoffs);
                Assert.Equal(new[] { atCutoff, freshImage, foreverFile }, next.Items.Select(clip => clip.Id));
                Assert.Null(next.NextCursor);
            }

            Assert.Null(repo.GetForPopup(expiredText, cutoffs));
            Assert.Null(repo.GetForPopup(expiredImage, cutoffs));
            Assert.NotNull(repo.GetForPopup(pinnedText, cutoffs));
            Assert.NotNull(repo.GetForPopup(foreverFile, cutoffs));
            Assert.NotNull(repo.GetForPopup(atCutoff, cutoffs));
            Assert.Null(repo.GetForPopup(atCutoff, new ClipboardRepository.PopupHistoryCutoffs(settings, now.AddSeconds(1))));

            settings.TextRetention = Retention.Forever;
            Assert.NotNull(repo.GetForPopup(expiredText, new ClipboardRepository.PopupHistoryCutoffs(settings, now)));
        }
        finally { File.Delete(archiveFile); }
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

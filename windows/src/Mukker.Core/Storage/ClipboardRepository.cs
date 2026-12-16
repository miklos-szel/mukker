using Microsoft.Data.Sqlite;
using Mukker.Core.Clipboard;
using Mukker.Core.Settings;

namespace Mukker.Core.Storage;

/// <summary>
/// The only owner of the clip_items table. Every deletion path also removes the row's sidecar
/// files (image PNG, rich text), so deleting never leaks disk.
/// </summary>
public sealed class ClipboardRepository
{
    private const string Columns =
        "id, kind, textContent, imagePath, imageWidth, imageHeight, previewText, sourceApp, createdAt, pinned, contentHash, lastUsedAt, richTextPath";
    private const string Order = "ORDER BY pinned DESC, COALESCE(lastUsedAt, createdAt) DESC";

    private readonly Database _db;
    private readonly string _dataDirectory;

    /// <summary>Fires after any change to the history.</summary>
    public event EventHandler? Changed;

    public ClipboardRepository(Database db, string dataDirectory)
    {
        _db = db;
        _dataDirectory = dataDirectory;
    }

    public string Resolve(string relative) => Path.Combine(_dataDirectory, relative.Replace('/', Path.DirectorySeparatorChar));

    private static ClipItem Map(SqliteDataReader r) => new()
    {
        Id = r.GetInt64(0),
        Kind = ClipItem.KindFromDb(r.GetString(1)),
        TextContent = r.IsDBNull(2) ? null : r.GetString(2),
        ImagePath = r.IsDBNull(3) ? null : r.GetString(3),
        ImageWidth = r.IsDBNull(4) ? null : r.GetInt32(4),
        ImageHeight = r.IsDBNull(5) ? null : r.GetInt32(5),
        PreviewText = r.IsDBNull(6) ? null : r.GetString(6),
        SourceApp = r.IsDBNull(7) ? null : r.GetString(7),
        CreatedAt = DbTime.FromDb(r.GetDouble(8)),
        Pinned = r.GetBoolean(9),
        ContentHash = r.GetString(10),
        LastUsedAt = r.IsDBNull(11) ? null : DbTime.FromDb(r.GetDouble(11)),
        RichTextPath = r.IsDBNull(12) ? null : r.GetString(12),
    };

    private List<ClipItem> Query(string where, Action<SqliteParameterCollection>? bind = null)
    {
        var list = new List<ClipItem>();
        _db.Read($"SELECT {Columns} FROM clip_items {where}", bind, r => list.Add(Map(r)));
        return list;
    }

    public ClipItem? Get(long id) => Query("WHERE id = $id", p => p.AddWithValue("$id", id)).FirstOrDefault();

    public ClipItem? GetForPopup(long id, PopupHistoryCutoffs? cutoffs)
    {
        if (cutoffs is not { } retention) return Get(id);
        return Query($"WHERE id = $id AND (pinned != 0 OR {RetainedByAge})", p =>
        {
            p.AddWithValue("$id", id);
            retention.Bind(p);
        }).FirstOrDefault();
    }

    public ClipItem? FindByHash(string hash) =>
        Query("WHERE contentHash = $h LIMIT 1", p => p.AddWithValue("$h", hash)).FirstOrDefault();

    /// <summary>History in display order: pinned first, then most recently used/created.</summary>
    public List<ClipItem> Page(int offset, int limit) =>
        Query($"{Order} LIMIT $l OFFSET $o", p => { p.AddWithValue("$l", limit); p.AddWithValue("$o", offset); });

    /// <summary>Case-insensitive substring search over preview, text and source app.</summary>
    public List<ClipItem> Search(string query, int offset, int limit)
    {
        var like = "%" + query.Replace("\\", "\\\\").Replace("%", "\\%").Replace("_", "\\_") + "%";
        return Query(
            $"WHERE previewText LIKE $q ESCAPE '\\' OR textContent LIKE $q ESCAPE '\\' OR sourceApp LIKE $q ESCAPE '\\' {Order} LIMIT $l OFFSET $o",
            p => { p.AddWithValue("$q", like); p.AddWithValue("$l", limit); p.AddWithValue("$o", offset); });
    }

    private const string PopupColumns = """
        id, kind, CASE WHEN length(CAST(textContent AS BLOB)) < 3072 THEN textContent END,
        imagePath, imageWidth, imageHeight, previewText, sourceApp, createdAt, pinned, contentHash, lastUsedAt, richTextPath,
        COALESCE(lastUsedAt, createdAt)
        """;
    private const string AfterCursor = """
        AND COALESCE(lastUsedAt, createdAt) <= $timestamp
        AND (COALESCE(lastUsedAt, createdAt), id) < ($timestamp, $after)
        """;
    private const string RetainedByAge = """
        COALESCE(COALESCE(lastUsedAt, createdAt) >= CASE kind
            WHEN 'text' THEN $textCutoff
            WHEN 'image' THEN $imageCutoff
            ELSE $fileCutoff
        END, 1)
        """;

    public readonly record struct HistoryCursor(bool Pinned, double Timestamp, long Id);

    public readonly struct PopupHistoryCutoffs
    {
        private readonly double? _text;
        private readonly double? _image;
        private readonly double? _file;

        public PopupHistoryCutoffs(ClipboardSettings settings, DateTime now)
        {
            _text = Cutoff(ClipKind.Text);
            _image = Cutoff(ClipKind.Image);
            _file = Cutoff(ClipKind.File);

            double? Cutoff(ClipKind kind) => settings.RetentionFor(kind) is { } span ? DbTime.ToDb(now - span) : null;
        }

        internal void Bind(SqliteParameterCollection parameters)
        {
            parameters.AddWithValue("$textCutoff", (object?)_text ?? DBNull.Value);
            parameters.AddWithValue("$imageCutoff", (object?)_image ?? DBNull.Value);
            parameters.AddWithValue("$fileCutoff", (object?)_file ?? DBNull.Value);
        }
    }

    internal static string PopupHistorySql(bool bounded, bool searching, bool filterExpired = false)
    {
        string columns = searching ? PopupColumns + ", textContent" : PopupColumns;
        string boundary = bounded ? AfterCursor : "";
        string retention = filterExpired ? $"AND {RetainedByAge}" : "";
        return $"SELECT {columns} FROM clip_items WHERE pinned = $pinned {boundary} {retention} {Order}, id DESC LIMIT $limit";
    }

    /// <summary>Reads a lightweight page in display order. Search inspects full text in bounded batches.</summary>
    public (List<ClipItem> Items, HistoryCursor? NextCursor) PopupPage(string query, HistoryCursor? after, int limit,
        CancellationToken cancellationToken = default, PopupHistoryCutoffs? cutoffs = null)
    {
        var matches = new List<ClipItem>();
        var seen = new HashSet<long>();
        if (after is { } cursor) seen.Add(cursor.Id);
        var needle = query.ToLowerInvariant();
        bool searching = needle.Length > 0;
        const int scanSize = 32;
        int requested = limit + 1;
        int batchSize = searching ? scanSize : requested;
        HistoryCursor? pageEnd = null;
        do
        {
            cancellationToken.ThrowIfCancellationRequested();
            int scanned = 0;
            HistoryCursor? next = null;
            // Each query fixes pinned so SQLite can seek into the timestamp index.
            foreach (bool pinned in after?.Pinned == false ? new[] { false } : new[] { true, false })
            {
                bool bounded = after is { } boundary && boundary.Pinned == pinned;
                bool filterExpired = !pinned && cutoffs.HasValue;
                _db.Read(PopupHistorySql(bounded, searching, filterExpired), p =>
                {
                    p.AddWithValue("$pinned", pinned);
                    p.AddWithValue("$limit", batchSize - scanned);
                    if (filterExpired && cutoffs is { } retention) retention.Bind(p);
                    if (bounded && after is { } start)
                    {
                        p.AddWithValue("$timestamp", start.Timestamp);
                        p.AddWithValue("$after", start.Id);
                    }
                }, row =>
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    if (matches.Count == requested) return;
                    scanned++;
                    var observed = new HistoryCursor(pinned, row.GetDouble(13), row.GetInt64(0));
                    next = observed;
                    if (seen.Contains(observed.Id)
                        || (searching && !Contains(6) && !Contains(7) && !Contains(14))) return;
                    matches.Add(Map(row));
                    seen.Add(observed.Id);
                    if (matches.Count == limit) pageEnd = observed;

                    bool Contains(int column) =>
                        !row.IsDBNull(column) && row.GetString(column).ToLowerInvariant().Contains(needle);
                });
                if (matches.Count == requested)
                {
                    matches.RemoveAt(limit);
                    return (matches, pageEnd);
                }
                if (scanned == batchSize) break;
            }
            if (scanned < batchSize) break;
            after = next;
        } while (true);
        return (matches, null);
    }

    public (int Count, long Bytes) Usage()
    {
        var count = 0;
        long bytes = 0;
        var paths = new List<string>();
        _db.Read("SELECT length(CAST(textContent AS BLOB)), imagePath, richTextPath FROM clip_items", null, r =>
        {
            count++;
            if (!r.IsDBNull(0)) bytes += r.GetInt64(0);
            if (!r.IsDBNull(1)) paths.Add(r.GetString(1));
            if (!r.IsDBNull(2)) paths.Add(r.GetString(2));
        });
        foreach (var path in paths)
        {
            try { bytes += new FileInfo(Resolve(path)).Length; }
            catch (IOException) { } // the clip might have expired during the scan
            catch (UnauthorizedAccessException) { }
        }
        return (count, bytes);
    }

    public int Count() => Convert.ToInt32(_db.Scalar("SELECT COUNT(*) FROM clip_items"));

    /// <summary>The newest text item by effective timestamp, ignoring pin order (the translate source).</summary>
    public ClipItem? NewestText() =>
        Query("WHERE kind = 'text' ORDER BY COALESCE(lastUsedAt, createdAt) DESC LIMIT 1").FirstOrDefault();

    /// <summary>The newest two text items by creation (fast append merges onto the second).</summary>
    public List<ClipItem> NewestTexts(int count) =>
        Query("WHERE kind = 'text' ORDER BY createdAt DESC, id DESC LIMIT $n", p => p.AddWithValue("$n", count));

    /// <summary>
    /// Inserts <paramref name="item"/> unless an item with the same hash exists. A duplicate is
    /// bumped (when <paramref name="moveToTop"/>) and gains rich text it lacked.
    /// Returns the stored item and whether it is new.
    /// </summary>
    public (ClipItem Item, bool IsNew) InsertOrTouch(ClipItem item, bool moveToTop)
    {
        var result = _db.InTransaction(() =>
        {
            var existing = FindByHash(item.ContentHash);
            if (existing != null)
            {
                if (moveToTop)
                {
                    existing.LastUsedAt = item.CreatedAt;
                    _db.Exec("UPDATE clip_items SET lastUsedAt = $t WHERE id = $id", p =>
                    {
                        p.AddWithValue("$t", DbTime.ToDb(item.CreatedAt));
                        p.AddWithValue("$id", existing.Id);
                    });
                }
                return (existing, false);
            }
            _db.Exec("""
                INSERT INTO clip_items(kind, textContent, imagePath, imageWidth, imageHeight, previewText, sourceApp, createdAt, pinned, contentHash, lastUsedAt, richTextPath)
                VALUES ($kind, $text, $img, $w, $h, $prev, $src, $created, $pinned, $hash, $last, $rtf)
                """, p =>
            {
                p.AddWithValue("$kind", ClipItem.KindToDb(item.Kind));
                p.AddWithValue("$text", (object?)item.TextContent ?? DBNull.Value);
                p.AddWithValue("$img", (object?)item.ImagePath ?? DBNull.Value);
                p.AddWithValue("$w", (object?)item.ImageWidth ?? DBNull.Value);
                p.AddWithValue("$h", (object?)item.ImageHeight ?? DBNull.Value);
                p.AddWithValue("$prev", (object?)item.PreviewText ?? DBNull.Value);
                p.AddWithValue("$src", (object?)item.SourceApp ?? DBNull.Value);
                p.AddWithValue("$created", DbTime.ToDb(item.CreatedAt));
                p.AddWithValue("$pinned", item.Pinned);
                p.AddWithValue("$hash", item.ContentHash);
                p.AddWithValue("$last", item.LastUsedAt is { } l ? DbTime.ToDb(l) : DBNull.Value);
                p.AddWithValue("$rtf", (object?)item.RichTextPath ?? DBNull.Value);
            });
            item.Id = Convert.ToInt64(_db.Scalar("SELECT last_insert_rowid()"));
            return (item, true);
        });
        Changed?.Invoke(this, EventArgs.Empty);
        return result;
    }

    public void SetRichTextPath(long id, string relativePath)
    {
        _db.Exec("UPDATE clip_items SET richTextPath = $p WHERE id = $id", p =>
        {
            p.AddWithValue("$p", relativePath);
            p.AddWithValue("$id", id);
        });
        Changed?.Invoke(this, EventArgs.Empty);
    }

    public void Touch(long id, DateTime when)
    {
        _db.Exec("UPDATE clip_items SET lastUsedAt = $t WHERE id = $id", p =>
        {
            p.AddWithValue("$t", DbTime.ToDb(when));
            p.AddWithValue("$id", id);
        });
        Changed?.Invoke(this, EventArgs.Empty);
    }

    public void SetPinned(long id, bool pinned)
    {
        _db.Exec("UPDATE clip_items SET pinned = $p WHERE id = $id", p =>
        {
            p.AddWithValue("$p", pinned);
            p.AddWithValue("$id", id);
        });
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Replaces a text item's content (fast append), its hash and preview; drops stale rich text.</summary>
    public void UpdateText(long id, string text, string hash)
    {
        var old = Get(id);
        _db.Exec("UPDATE clip_items SET textContent = $t, contentHash = $h, previewText = $p, richTextPath = NULL WHERE id = $id", p =>
        {
            p.AddWithValue("$t", text);
            p.AddWithValue("$h", hash);
            p.AddWithValue("$p", ClipText.Preview(text));
            p.AddWithValue("$id", id);
        });
        if (old?.RichTextPath != null) DeleteFileIfUnreferenced(old.RichTextPath);
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Merges only while the expected text rows are still the two newest copies.</summary>
    public bool TryMergeText(ClipItem target, ClipItem fragment, string merged, DateTime when)
    {
        var hash = ClipText.Sha256(merged);
        var preview = ClipText.Preview(merged);
        var result = _db.InTransaction<(bool Updated, string? RichTextPath)>(() =>
        {
            var newest = NewestTexts(2);
            if (newest.Count != 2 || !Matches(newest[0], fragment) || !Matches(newest[1], target))
                return (false, null);

            var updated = _db.Exec("""
                UPDATE clip_items
                SET textContent = $text, contentHash = $hash, previewText = $preview,
                    richTextPath = NULL, lastUsedAt = $used
                WHERE id = $id
                """, p =>
            {
                p.AddWithValue("$text", merged);
                p.AddWithValue("$hash", hash);
                p.AddWithValue("$preview", preview);
                p.AddWithValue("$used", DbTime.ToDb(when));
                p.AddWithValue("$id", target.Id);
            });
            return (updated == 1, newest[1].RichTextPath);
        });

        if (!result.Updated) return false;
        if (result.RichTextPath is { } path) DeleteFileIfUnreferenced(path);
        Changed?.Invoke(this, EventArgs.Empty);
        return true;

        static bool Matches(ClipItem current, ClipItem expected) =>
            current.Id == expected.Id && current.Kind == expected.Kind && current.Pinned == expected.Pinned
            && current.ContentHash == expected.ContentHash && current.TextContent == expected.TextContent;
    }

    public void Delete(long id)
    {
        DeleteRows(() => Query("WHERE id = $id", p => p.AddWithValue("$id", id)));
    }

    /// <summary>Archive one row at a time, then delete unpinned items only if every write succeeded.</summary>
    public void ClearUnpinned(string? archiveDirectory = null)
    {
        var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        _db.InTransaction(() =>
        {
            if (archiveDirectory != null)
                _db.Read($"SELECT {Columns} FROM clip_items WHERE pinned = 0 AND kind = 'text'", null,
                    row => ForeverHistoryArchive.Archive([Map(row)], archiveDirectory));
            _db.Read("SELECT imagePath, richTextPath FROM clip_items WHERE pinned = 0", null, row =>
            {
                if (!row.IsDBNull(0)) paths.Add(row.GetString(0));
                if (!row.IsDBNull(1)) paths.Add(row.GetString(1));
            });
            return _db.Exec("DELETE FROM clip_items WHERE pinned = 0");
        });
        foreach (var path in paths) DeleteFileIfUnreferenced(path);
        Changed?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>Keeps at most <paramref name="max"/> items, deleting the oldest unpinned ones.</summary>
    public List<ClipItem> TrimTo(int max, string? archiveDirectory = null, Func<bool>? stillCurrent = null) => DeleteRows(() =>
    {
        var total = Count();
        if (total <= max) return [];
        return Query("WHERE pinned = 0 ORDER BY COALESCE(lastUsedAt, createdAt) ASC, id ASC LIMIT $n",
            p => p.AddWithValue("$n", total - max));
    }, archiveDirectory, stillCurrent);

    /// <summary>Unpinned items of <paramref name="kind"/> whose effective timestamp is before the cutoff.</summary>
    public List<ClipItem> ExpiredItems(ClipKind kind, DateTime cutoff) =>
        Query("WHERE pinned = 0 AND kind = $k AND COALESCE(lastUsedAt, createdAt) < $c", p =>
        {
            p.AddWithValue("$k", ClipItem.KindToDb(kind));
            p.AddWithValue("$c", DbTime.ToDb(cutoff));
        });

    public List<ClipItem> PurgeOlderThan(ClipKind kind, DateTime cutoff, string? archiveDirectory = null, Func<bool>? stillCurrent = null) =>
        DeleteRows(() => ExpiredItems(kind, cutoff), archiveDirectory, stillCurrent);

    // Selection and deletion must share the same lock. The user can pin a
    // clip on the UI thread while background retention is in progress.
    private List<ClipItem> DeleteRows(Func<List<ClipItem>> select, string? archiveDirectory = null, Func<bool>? stillCurrent = null)
    {
        var items = _db.InTransaction(() =>
        {
            var victims = select();
            if (victims.Count == 0 || stillCurrent?.Invoke() == false) return new List<ClipItem>();
            if (archiveDirectory != null) ForeverHistoryArchive.Archive(victims, archiveDirectory);
            // Settings have a separate lock. Archive I/O can outlive the policy.
            if (stillCurrent?.Invoke() == false) return new List<ClipItem>();
            foreach (var it in victims)
                _db.Exec("DELETE FROM clip_items WHERE id = $id", p => p.AddWithValue("$id", it.Id));
            return victims;
        });
        foreach (var it in items)
        {
            if (it.ImagePath != null) DeleteFileIfUnreferenced(it.ImagePath);
            if (it.RichTextPath != null) DeleteFileIfUnreferenced(it.RichTextPath);
        }
        if (items.Count > 0) Changed?.Invoke(this, EventArgs.Empty);
        return items;
    }

    private void DeleteFileIfUnreferenced(string relative)
    {
        var refs = Convert.ToInt64(_db.Scalar(
            "SELECT COUNT(*) FROM clip_items WHERE imagePath = $p OR richTextPath = $p",
            p => p.AddWithValue("$p", relative)));
        if (refs > 0) return;
        try { File.Delete(Resolve(relative)); } catch { /* best effort */ }
    }

    /// <summary>Removes image/rich-text files that no row references (crash leftovers). Run at launch.</summary>
    public int RemoveOrphanedSidecarFiles()
    {
        var referenced = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        _db.Read("SELECT imagePath, richTextPath FROM clip_items", null, r =>
        {
            if (!r.IsDBNull(0)) referenced.Add(r.GetString(0));
            if (!r.IsDBNull(1)) referenced.Add(r.GetString(1));
        });
        var removed = 0;
        foreach (var sub in new[] { "images", "richtext" })
        {
            var dir = Path.Combine(_dataDirectory, sub);
            if (!Directory.Exists(dir)) continue;
            foreach (var f in Directory.EnumerateFiles(dir))
            {
                var rel = sub + "/" + Path.GetFileName(f);
                if (referenced.Contains(rel)) continue;
                try { File.Delete(f); removed++; } catch { /* ignore */ }
            }
        }
        return removed;
    }
}

# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Mukker is a native macOS menu-bar utility combining nine feature sets — two of which used to be
separate apps:

- **Clipboard history + snippets** (with rich-text support; no auto-expansion). A global shortcut
  (⌘E default) pops a centered floating panel showing text/image clipboard history and snippet
  collections, and pastes the selected item into the previously-active app via simulated ⌘V.
- **Screen capture + annotation.** A global hotkey (or the menu-bar menu) triggers an area,
  full-screen, or scrolling capture; the capture opens in a borderless editor window with a
  toolbar for annotating (arrow, line, rectangle, rounded rectangle, ellipse, text, highlight,
  blur/pixelate, freehand pen, numbered counter), cropping, then copying to the clipboard or
  saving a PNG/JPEG. The capture side is **stateless** — captures live only until copied or
  saved; there is no capture history.
- **Keep Awake.** A menu-bar toggle that holds an IOKit power assertion so the Mac stops idling to
  sleep, for a configurable duration (**2 hours** by default) after which it releases itself. It
  needs no permissions and touches neither the database nor any other subsystem.
- **Calendar.** The menu bar item *is* the date — a drawn calendar glyph carrying today's day
  number, optionally with text beside it — and clicking it drops down a pageable month grid with
  the selected day's events read from the system calendars, above the rest of the menu. Read-only
  in both directions: it never writes an event and never stores one.
- **Window tiling.** Four global shortcuts (⌃⌘←/→/↓/↑ by default) that snap the frontmost window
  to a half of whichever screen it is already on, via the Accessibility API. Stateless — it reads
  a window, moves it and forgets it; there is no window history and no restore.
- **Bandwidth monitor.** The current download/upload rate across the hardware network interfaces,
  drawn as an inverted badge to the *left* of the date glyph (`↓1,1 ↑0,3 Mbps`), sampled every
  **5 s** by default; plus per-interface transfer totals (today, optionally this week/month) in a
  *Network* submenu. Needs no permissions and never touches the database.
- **Mouse battery.** The battery level of a connected wireless Razer Viper, read over USB, as a
  coloured dot + percentage inside a *Mouse* submenu (the submenu's own title is just "Mouse"), with
  a warning row at the top of the menu below a threshold (**15%** by default, 5–40% in Settings). Needs no permissions and never touches the database. macOS only — not ported.
- **Translate.** Three global shortcuts (⌘⇧E → English, ⌘⌥E → Hungarian, ⌃⌘E → German by default),
  plus a fourth (⌥⇧⌘E) whose target follows the source's detected language (Hungarian from
  English/German, German from Hungarian by default), send the text
  selected in the frontmost app — read through Accessibility, then copied — or, with nothing
  selected, the newest text entry of the clipboard history to a command-line client signed in with
  the user's own subscription — the Codex CLI (ChatGPT, the default) or the Claude Code CLI — and
  show the result in a floating panel, copying it to the clipboard. No API key; the Accessibility
  grant is optional (without it only history is used). It is the only feature that sends anything
  off the Mac and the only one that spawns a process.
- **Dictation.** Hold **right ⌥** (default; fn or a custom combo are options), speak, release: the
  microphone is transcribed **on the Mac** by transcribe.cpp (Metal) and the text is pasted into
  the frontmost app through `Paster.pasteText`, so it also lands on the clipboard and in history.
  Hold-or-tap by default (≥300 ms is push-to-talk, a shorter tap latches), push-to-talk and toggle
  selectable. Models (Whisper Large v3 Turbo by default, Parakeet Ultra, Whisper Small) are
  downloaded on demand, pinned and checksum-verified. Languages: English, German, Hungarian only.

The sides are deliberately independent at runtime. The only things they share are
`PermissionsService`, `HotKeyManager`/`ShortcutSettings`, `Log`, `AppPaths`, `Branding`, the
`AppDelegate`, the menu bar item (`MenuBarController`), the Settings window and `AudioDevices`
(CoreAudio lookups for the chime and Dictation). Emergent integration: a capture copied to the clipboard
is picked up by `ClipboardMonitor` like any other copy, so captures land in history for free.

## Windows port

`windows/` is a separate .NET 8 / WPF port of four feature sets (clipboard + snippets, capture,
translate, dictation, plus the hourly chime) with its own `windows/CLAUDE.md`. It is not part of the Xcode
build or the release workflow. This Swift app is its behavioural spec: when a Mac feature changes
in a way the port shares (translate, clipboard policy, snippets format, schema, dictation catalog
and rules), port it there too.
Both apps' icons (`AppIcon.appiconset` PNGs and `windows/…/mukker.ico`) are generated by
`scripts/make-icons.py`, and the dictation cues (`App/Resources/Sounds/*.wav` and
`windows/…/Assets/Sounds/*.wav`) by `scripts/make-sounds.py` — change them there and re-run,
never edit the files by hand.
Windows Dictation defaults to **Ctrl+Win** (no fn key on Windows) and ships in the **x64 build
only** — transcribe.cpp publishes no Windows arm64 build.

## Naming

The app is **Mukker** throughout — product name, bundle identifier, storage folder and export
format all agree, and nothing in the tree carries an earlier identity: the one-shot migration that
adopted data written under the pre-rename name has been removed, so there is no legacy path left to
preserve.

Identity is split into two halves that behave differently on a rename:

| Follows the product name | Frozen until deliberately migrated |
| --- | --- |
| Window titles, menus, alerts (`Branding.name`) — saved screenshots are `scr_<date>_<time>` and never carry the name | Bundle ID `com.mukker.Mukker` — changing it resets TCC grants and hands the app an empty defaults domain |
| `project.yml` `name:`, the `.xcodeproj`, the built `.app`, the scheme | `Branding.supportFolderName` + `databaseFileName` → `~/Library/Application Support/Mukker/mukker.sqlite` |
| Repo/README headings | `Branding.snippetExportFormat` (`mukker.snippets.v1`) and the `Mukker*` exporter/importer types |

The frozen half may only change together with a migration step that adopts the old value, and no
such step exists in the tree any more — so each constant now costs something specific on its own:
`supportFolderName`/`databaseFileName` orphan the database and its sidecars (the app starts from an
empty history), the bundle ID resets TCC grants and hands the app an empty defaults domain (history
survives, settings and permissions don't), and `snippetExportFormat` makes previously exported
snippet files unreadable unless the old string is added to `MukkerExport.acceptedFormats`.
`scripts/rename.sh` derives its protect-list from these constants and skips doc lines mentioning
them, so a plain rename can never silently rewrite them.

## Build / test / run

The Xcode project (`Mukker.xcodeproj` — named after `project.yml`'s `name:`) is
**generated from `project.yml`** by
[xcodegen](https://github.com/yonaskolb/XcodeGen). Treat `project.yml` as the source of truth —
edit it and re-run `xcodegen generate` (or `make generate`). Do not hand-edit the `.xcodeproj`;
it is not checked in.

```bash
make build        # regenerate project + build Debug
make test         # run all tests
make test-one ONLY=SnippetBundleImporterTests/testParsesProvidedFixture   # single test
make run          # quit any running instance, build, launch
make rebuild      # quit + clean + regenerate + build + launch
make quit         # quit cleanly (no Dock icon, so AppleScript/pkill)
make dmg          # Release .dmg into dist/ (ad-hoc, or Developer ID + notarized — see Code signing)
make tap-status   # show the local Homebrew tap checkout (git status/remote/last commit)
make brew-upgrade # brew update, show the tap, brew upgrade --cask mukker
```

SPM dependencies (resolved on first build): `GRDB.swift` (SQLite), `HotKey` (Carbon global-hotkey
wrapper), `ZIPFoundation` (.alfredsnippets unzip).

## Renaming the app

The product name is **not** baked into the tree, and this is load-bearing — don't undo it:

- Source directories are `App/` and `AppTests/`, never named after the product.
- `Makefile` and `scripts/build-dmg.sh` read the scheme/app name out of `project.yml`
  (`awk '/^name:/{print $2; exit}'`).
- Every user-facing name comes from **`App/Support/Branding.swift`** (`Branding.name`, read from
  `CFBundleName` at runtime). Never hardcode the app name in a string literal — interpolate
  `Branding.name`.
- The Swift module is pinned to **`AppCore`** via `PRODUCT_MODULE_NAME` in `project.yml`, so
  `@testable import AppCore` survives a rename. Don't let the module name track the product name —
  `make build` compiles only the app target, so a broken test import hides until `make test`; use
  `make build-tests` for a fast compile-only check of the test target.
- `scripts/rename.sh NewName [--bundle-id …] [--repo …]` (or `make rename NAME=NewName`) does the
  rest: `project.yml` (name, target key, `CFBundleName`/`DisplayName`, the test target's dependency
  and `TEST_HOST`), `Info.plist`, optionally `Branding.repoURL`, the docs, then a clean
  `xcodegen generate`. It has already been used once.

Two constants in `Branding` are **frozen** and must not follow a rename:
`supportFolderName` (the Application Support folder holding the database + sidecars — renaming
orphans user data) and `snippetExportFormat` (the wire format string in exported snippet files).
The rename script skips doc lines mentioning either, plus the bundle ID — a blanket
find-and-replace across the docs turns accurate statements into false ones, which is exactly what
happened the first time.
`MukkerExporter`/`MukkerImporter`/`MukkerExport` are named after the file format, not the product,
so they only move when the format does — and when it moves, the old string must stay in
`MukkerExport.acceptedFormats` or previously exported files stop importing.

A bundle-ID change also resets TCC, so a rename that touches it costs the user their Accessibility
and Screen Recording grants — there is no way to migrate those.

## Architecture

**Layering (strict, top → bottom):** `App` → `Features` → `Core` + `Storage` → `Support`.
Higher layers may import lower; never the reverse.

**Singleton coordinators.** Long-lived services are a `static let shared`, almost all on a
`@MainActor` type: `SnippetCache`, `ClipboardCache`, `ClipboardSettings`, `CaptureSettings`,
`ShortcutSettings`, `HotKeyManager`, `ClipboardRetentionService`, `FastAppendService`,
`PermissionsService`, `LoginItemService`, `PopupWindowController`, `CaptureCoordinator`,
`ScreenCaptureService`, `ScrollingCaptureService`, `EditorWindowController`, `AppIconCache`,
`ClipThumbnailCache`, `KeepAwakeSettings`, `KeepAwakeService`, `WindowTilingSettings`,
`WindowTiler`, `CalendarSettings`, `CalendarEventsService`, `HourlyChimeService`,
`BandwidthSettings`, `BandwidthService`, `TranslationSettings`, `TranslationService`,
`TranslationPanelController`, `SelectedTextReader`, `MouseBatterySettings`, `MouseBatteryService`,
`DictationSettings`, `DictationService`, `DictationKeyMonitor`, `DictationModelStore`,
`TranscriptionEngine`, `DictationOverlayController`. Four are plain (non-isolated) classes: `AppDatabase`,
`ClipboardMonitor` and `Paster` (whose entry points are individually `@MainActor`, and
`ClipboardMonitor` hands work to a background queue) and `ActiveAppTracker`.
`AppDelegate.applicationDidFinishLaunching` wires them together — start there to follow runtime
flow. There is **no SwiftUI `App` type**: its only scene was the old `MenuBarExtra`, so the entry
point is a plain AppKit `App/App/main.swift`.

### Shared plumbing

- **`PermissionsService`** is the single owner of both TCC permissions. Screen Recording
  (`hasScreenRecordingPermission` / `requestScreenRecordingPermission` / `ensureScreenRecording`)
  and Accessibility (`hasAccessibilityPermission` / `requestAccessibilityPermission` /
  `ensureAccessibility(reason:)`), each with an "open System Settings" helper and a denied-alert.
  Callers use the `ensure*` methods; the settings pane uses the raw checks plus a 1 s poll. One
  Accessibility grant serves six subsystems: `Paster` (⌘V), `FastAppendService` (global ⌘C
  monitor), `ScrollingCaptureService` (synthetic scroll), `WindowTiler` (moving windows),
  `SelectedTextReader` (the selection the translate hotkeys send — read without prompting, and
  silently skipped without the grant) and `DictationKeyMonitor` (global `flagsChanged`/`keyDown`
  monitors for the fn / right-⌥ trigger and Esc).
  **Microphone** (`hasMicrophonePermission` / `requestMicrophonePermission` /
  `ensureMicrophone()` / `openMicrophoneSettings`) is Dictation's; it needs
  `NSMicrophoneUsageDescription` in `project.yml` and the `com.apple.security.device.audio-input`
  entitlement (`App/Resources/App.entitlements`, hardened runtime).
  **Calendars** (`hasCalendarAccess` / `requestCalendarAccess` / `openCalendarSettings`) is
  read-only and feeds the menu bar calendar's event rows; requesting it without
  `NSCalendarsFullAccessUsageDescription` in `project.yml` terminates the app.
  Don't add a second permissions type.
- **`ShortcutSettings`** holds all sixteen global combos (`popupCombo`, `areaCombo`,
  `fullscreenCombo`, `scrollCombo`, `tileLeftCombo`/`tileRightCombo`/`tileTopCombo`/
  `tileBottomCombo`, plus `translateEnglishCombo`/`translateHungarianCombo`/`translateGermanCombo`/`translateAutoCombo`, `dictationCombo`, `dictationEnglishCombo`/`dictationGermanCombo`/`dictationHungarianCombo`) as `HotKey.KeyCombo`s persisted to `UserDefaults`, and publishes
  `comboChanges` — whose `dropFirst(n)` **must equal the number of merged publishers**, because
  `@Published` replays on subscribe. `@Published` also emits from `willSet`, *before* the new
  value is stored, so a subscriber must either use the emitted value or be delivered on a later
  run-loop pass: **`HotKeyManager`** subscribes with `.receive(on: RunLoop.main)` and then
  re-registers every hotkey (re-reading synchronously registered the combo being replaced and
  made the tiling switch work backwards); the `HotKey` objects must be retained or the shortcuts
  die. The same trap applies to every `objectWillChange`/`$property` sink in the app. Each shortcut is
  a `HotKeyManager.Action` carrying an `isEnabled` closure, so a switched-off feature's combos are
  *not registered* rather than registered-and-ignored — that is what frees ⌃⌘arrows for other
  apps; `start(…, reloadOn:)` takes an extra re-register trigger for a flag living outside
  `ShortcutSettings`. The menu-bar glyphs derive from the same object via
  `KeyCombo.nsKeyEquivalent`, so menu, settings and live hotkey can never drift — note that
  helper takes the first character of the key's description and so yields a garbage glyph for
  arrow keys; special-case it before putting any arrow-bound action in the menu bar.
  **`ShortcutRecorderField.isAcceptable`** is the acceptance rule for a *newly recorded* combo:
  it needs ⌘, ⌃ or ⌥ (bare F1–F20 excepted), since a global hotkey swallows its key in every
  app. It is enforced only in the recorder — combos already stored are loaded and registered
  as-is, so a modifier-less one from an older build keeps working until re-recorded. The
  recorder's app-wide key monitor ends when the field leaves its window, the window resigns key
  or the button is deallocated.
- **Menu bar:** one `NSStatusItem` owned by `MenuBarController` (`App/App/MenuBarController.swift`)
  — *not* a SwiftUI `MenuBarExtra`, which in `.menu` style can only hold buttons and text and so
  cannot host the calendar. Order: the low-mouse-battery warning row (only below the threshold, not while charging), the calendar, the selected day's event rows, then (while enabled)
  a *Network*, a *Clipboard & Snippets*, a *Capture*, a *Dictation*, a *Mouse* (while a supported mouse is attached) and — always last — a *Keep Awake* submenu, with only Settings and Quit at the top
  level. The menu is **rebuilt from scratch in `menuNeedsUpdate(_:)`**, so the Keep Awake label,
  its countdown line and every shortcut glyph are re-read from their settings objects on each open
  rather than observed — and `calendarModel.reset()` belongs there too, *before* `buildItems()`,
  because AppKit asks for the items before `menuWillOpen`. Items carry closures via
  `ActionMenuItem`; glyphs come from `KeyCombo.nsKeyEquivalent`, and a status menu's key
  equivalents only fire while the menu is open, so they advertise the global hotkey rather than
  competing with it.
- **Settings:** one `NavigationSplitView` left sidebar (`Features/Settings/SettingsWindow.swift`)
  grouped into *Features* (`ClipboardPane`, `CapturePane`, `KeepAwakePane`, `WindowTilingPane`,
  `CalendarPane`, `NetworkPane`, `MousePane`, `TranslatePane`, `DictationPane`) and *General*
  (`HotkeysPane`, `PermissionsPane`, `AboutPane`). Add a
  feature-specific setting to its own pane, not to the shared ones. (`WindowTilingPane` keeps its
  four shortcut recorders next to its on/off switch rather than in `HotkeysPane`, since the switch
  is what decides whether they exist, and `TranslatePane`/`DictationPane` do the same with theirs — but *not* the Accessibility grant it needs: permissions are
  granted and shown in `PermissionsPane` only, never duplicated into a feature pane.)

### Clipboard & snippets

**The popup flow (the load-bearing one):**
1. `HotKeyManager` fires → `PopupWindowController.toggle()` — the hotkey **toggles**, so a second
   press closes the popup. The menu's "Show Clipboard & Snippets" routes through
   `AppDelegate.showPopup()` (always shows).
2. `PopupWindowController.show()` first calls `ActiveAppTracker.shared.captureFrontmost()` —
   **this must happen before `NSApp.activate(...)`** or we lose the target app. It sets
   `viewModel.onRequestClose` once at panel creation, and calls `viewModel.reset()` on every show
   so each open starts at the top level with an empty query. The panel is sized **as a percentage
   of the primary screen's `visibleFrame`** (`ClipboardSettings.popupSizePercent`, 0.3–0.9,
   default 0.6) via `popupSize(for:)`, fitting the reference aspect ratio (`baseSize` 820×480)
   into that percentage; the size is re-applied on every show. `PopupRootView` derives the
   results-list width from `PopupWindowController.listWidthFraction` so the split stays
   proportional at any size.
3. `PopupPanel` (a borderless `NSPanel` with `.nonactivatingPanel` + `.floating`) hosts a SwiftUI
   tree via `NSHostingView`. `PopupViewModel` is the only environment object.
4. The popup is a **single unified list** (no sidebar tabs): `Collections`/`Snippets` section
   first, then `Clipboard History`, each with a header; rows are dense. Search filters snippets by
   **name + keyword only** (`SnippetCache.filterByName`, never content); clip items by
   preview/content/source app. Live filtering depends on `PopupSearchField.controlTextDidChange`
   (an `NSTextField`'s target/action alone does NOT fire per keystroke — don't remove it). Enter on
   a `.collection` drills in; Enter on a `.snippet`/`.clip` pastes and closes; **Esc always closes**
   (drill-out is via the `‹ All` breadcrumb or left-arrow at caret start). Keyboard intent lives on
   the view model (`submit`/`activate`/`cancel`/`drillOutIfEmpty`/`drillInIfCollection`) — views
   call those, no logic in `body`. **Region backgrounds** route through `PopupPalette`, which reads
   `ClipboardSettings` popup appearance keys; a user-configurable colored bezel is a
   `RoundedRectangle strokeBorder` in `PopupRootView`. Colors persist as `#RRGGBBAA` hex via
   `Color+Hex.swift`. Default: white background, 7 pt orange bezel, both on. Changes take effect
   the next open.
5. `Paster.paste(_:)` (`@MainActor`) writes to `NSPasteboard.general`, optionally bumps
   `lastUsedAt` (`moveToTopOnUse`), re-activates the captured app and, after 80 ms, sends a CGEvent
   ⌘V to `cghidEventTap` once that app is frontmost (polled for up to ~0.5 s) and the clipboard
   still holds our write. Anything else degrades to copy-only with a short notice; the outcome is
   in `Log.paste`. **The popup's target is the app, never its focused element**: Chromium/Electron
   apps report none until asked to build their AX tree, and requiring one made 1.7.0 refuse to
   paste into browsers. Dictation does re-check the element, but only if one was captured. `paste(_:)`
   calls `ClipboardMonitor.suppressNextChange()` after its write so a pasted history item is not
   re-captured as a fresh copy; `pasteText` (snippets) deliberately still lands in history.

**Popup refreshes.** `PopupViewModel.reset()` and `enter()` rebuild the results **once**, however
many properties they change. Cache publishes (`objectWillChange`, i.e. before the change) are
coalesced into one deferred refresh, and skipped entirely while `isPanelVisible` is false —
`PopupWindowController` keeps that flag in step, and the next show's `reset()` rebuilds anyway.
The selected text clip's full text is resolved once per selection (`selectedPreview`).

**Star → snippet.** The preview's star asks for names through `SnippetNamePrompt` (modal
`NSAlert`s with accessory fields — the popup is a non-activating panel, so a SwiftUI sheet is
unreliable; `PopupWindowController` ignores focus changes during the modal session). The naming
rule — trim, a blank entry falls back to the default (first non-blank line, 50 chars) or, for a
rename, keeps the old name, and a **100-character cap** — lives in `SnippetNaming` and is shared
with the Snippets Manager and the snippet editor. `PopupViewModel.addClip(...)` throws, and the
star only flashes on success.

**Caches (the snappy path).** `SnippetCache.shared` keeps all collections + snippets in memory;
`ClipboardCache.shared` keeps the most recent ~500 items. The popup reads exclusively from caches
(zero DB hits per ⌘E after launch). Writes go through the repositories **and** update the cache:
viewmodel write methods call `SnippetCache.shared.loadAll()` after committing;
`ClipboardMonitor` calls `ClipboardCache.shared.insertNew(_:)` after each insert (a re-copy bumps
`lastUsedAt` instead — see `persist`). `ClipThumbnailCache` serves image rows/preview so list
rendering never decodes a full PNG: it decodes through ImageIO's thumbnail API (downsampling
while decoding) into `NSCache`s. For text items the cache strips `textContent` above **3 KB**
(`textInlineThreshold`); `PopupViewModel` fetches the full text via `ClipboardCache.fullText(for:)`
— for the preview (`selectedPreview`) and before handing an item to `Paster`
(`resolvedForPaste`), which only ever writes what it is given. A capture that trims history
removes the trimmed rows from `ClipboardCache` too (`remove(id:)`), or the popup would keep
offering items whose files are gone.
Search keys are **lowercased copies** of the searched fields, built once per cache change
(`ClipboardCache` lazily on the first search, `SnippetCache` in `loadAll`), so a keystroke
lowercases only the query. Keep it `lowercased()` + `contains`, not a `.caseInsensitive` search:
that folds "ß"/"ss" and ligatures differently and would change which items a query finds.

**Clipboard settings & services.** `ClipboardSettings.shared` is the single source of truth for
clipboard prefs. It is a `@MainActor ObservableObject` backed by computed properties over
`UserDefaults` that fire `objectWillChange` on write — **do not** switch these to `@AppStorage`;
`@AppStorage` inside an observable object does not publish changes. (`CaptureSettings` uses
`@Published` + `didSet` instead; both patterns are fine, don't unify them for its own sake.)
- `ClipboardMonitor` reads settings each tick. **`shouldRecord(_:sourceApp:settings:)`** is the
  one capture policy: not from an ignored app and, with `ignoreConcealedItems` on, not sensitive —
  a marker type in `sensitiveTypeIdentifiers` (nspasteboard.org Concealed/Transient/AutoGenerated,
  plus `com.agilebits.onepassword`) or a Chromium source URL from a listed password-manager
  extension. Then each kind is gated on its `keep*` toggle; a `.fileURL` copy stops there even
  with `keepFiles` off (Finder also puts the icon and the name on the pasteboard, which must not
  land as an image or text).
- **Copied HTML** is passed through `HTMLSanitizer` (strips every element/attribute/CSS construct
  that could make WebKit's importer load something) and converted to RTF only for a **new**,
  size-checked, non-duplicate text item, with a 2 s import timeout. A re-copy is only offered
  native RTF, to fill in a row stored without formatting.
- **Row first, then sidecar.** `persist` inserts the row and only then writes its PNG/RTF
  (`AppPaths.writePrivateFile`, deliberately not `.atomic`); a failed required write deletes the
  row again. That ordering is what makes the launch-time orphan sweep
  (`ClipboardRepository.removeOrphanedSidecarFiles`, run off main from `AppDelegate`) race-free:
  every file on disk already has its row. Don't reorder it, and don't write sidecars through a
  temporary file.
- **Images are canonicalised off main**: `captureImage` reads the raw bytes on main, re-encodes
  and hashes on a serial background queue, and hands back with
  `RunLoop.main.perform(inModes: [.common])` — not `DispatchQueue.main`, which a tracking menu
  never drains — so copy order is kept and `createdAt` is taken at copy time. The encoder is the
  **original** NSImage → TIFF → `NSBitmapImageRep` → PNG pipeline on purpose: its bytes' hash is
  the dedupe key already stored for every image, and ImageIO's encoder produces different bytes
  (it drops a retina screenshot's `pHYs` chunk), so switching would break dedupe of existing
  history.
- `ClipboardRetentionService` sweeps hourly via `ClipboardRepository.purgeOlderThan(kind:cutoff:)`
  (which picks victims from id/timestamps and fetches full rows only for them), and on settings
  change **only when a `RetentionSnapshot`** (the three periods + three keep toggles) actually
  differs — taken after delivery on the run loop, since `objectWillChange` fires before the
  write. **Sidecar files** (image PNGs, RTFs) are removed by the repository itself on every
  deletion path — keep it that way; deleting rows without their files leaks disk.
- `FastAppendService` installs a global ⌘C monitor only while `fastAppendEnabled` is on; a double-tap within 0.5 s appends the copied
  text onto the previous text item, removes the unmerged transient second-copy fragment from history, and optionally writes the merged result back to the pasteboard
  (calling `ClipboardMonitor.suppressNextChange()` so we don't re-capture our own write). It goes
  through the same `shouldRecord` policy and `keepText` gate, and merges only when the newest
  text item's hash is the copied text (otherwise the monitor hasn't recorded it and the merge
  would hit the wrong item).

**Storage.** GRDB `DatabaseQueue` at `~/Library/Application Support/Mukker/mukker.sqlite`
(both parts come from `Branding` — see *Naming* above).
Schema is owned by `AppDatabase.migrator`; add schema via a new `registerMigration("vN")` block,
never edit an existing one (currently `v1`, `v2_lastUsed`, `v3_richText`, `v4_orderIndex` —
an expression index on `(pinned, COALESCE(lastUsedAt, createdAt))` that the history query and
trim rely on not to sort the whole table). Models (`ClipItem`,
`Snippet`, `SnippetCollection`) conform to `FetchableRecord, MutablePersistableRecord` with
explicit `Columns` enums — use those for type-safe queries, not raw SQL. The Swift type is
`SnippetCollection` (not `Collection`) to avoid a stdlib clash. Repositories are the only callers
of `dbQueue`. Clip history is ordered by `pinned DESC, COALESCE(lastUsedAt, createdAt) DESC`.
Image items are PNG files under `AppPaths.imagesDirectory`, named by SHA-256 of the PNG bytes (the
same hash used in `content_hash` for dedupe); `ClipboardMonitor` re-encodes pasteboard TIFF/PNG to
a canonical PNG before hashing so identical images dedupe regardless of source format.
The support folder is **owner-only**: directories `0700`, the database, its `-wal`/`-shm` and
every sidecar `0600` (`AppPaths`); `tightenPermissions(under:)` fixes older trees at launch.

**Import/export.** `.alfredsnippets` is a **read-only** import format (`SnippetBundleImporter`).
The fixture `AppTests/Fixtures/test.alfredsnippets` is the canonical test asset and round-trip
target. Imports are bounded before anything is read: a bundle is refused above 10 MB declared
uncompressed size or 5,000 entries (`SnippetBundleImporter.checkLimits`, before unzipping), a
native file above 20 MB (`MukkerImporter.maxFileBytes`). Native export uses our own JSON versioned via the `format` string
(`Branding.snippetExportFormat`). `SnippetRepository.importCollection` is **idempotent by
(collection name, snippet uid)** — re-importing the same file must not create duplicates.

### Capture & annotation

**Capture flow:** hotkey/menu → `CaptureCoordinator` → `PermissionsService.ensureScreenRecording()`
→ `ScreenCaptureService` grabs the display as a frozen `CGImage` → `SelectionOverlayWindow` lets
the user drag a region → crop the frozen image → routed by `CaptureSettings.afterCapture`
(show/copy/save) in `AppDelegate.handleCapture`. `ImageExporter.saveSilently` returns a
`Result` and **never overwrites** — files are named `scr_yyyy-MM-dd_HH-mm-ss.png` (no spaces, POSIX
locale, `AppPaths.suggestedFileName`; the Windows port's `ExportNaming` matches), a taken name gets
"_2", "_3", … and the write uses
`.withoutOverwriting`. A failed after-capture save opens the capture in the editor with an alert;
the editor's own save flashes the error. Don't drop the failure on the floor.

**Editor model:** annotations are value types in an ordered array on `EditorViewModel`; the canvas
(`FlatCanvas`) is a `ZStack` of a white matte + the base image + an `AnnotationLayer` (a single
SwiftUI `Canvas` that draws every annotation) + the interactive `ToolGestureHandler` overlay.
Export flattens `FlatCanvas` to a `CGImage` via SwiftUI `ImageRenderer`. `copyToClipboard()`/
`save()` fire `EditorViewModel.requestClose` when the matching `closeAfterCopy`/`closeAfterSave`
toggle is on.

- **Base image is a movable layer** (`imageOrigin`, in canvas points): the pointer tool drags it,
  crop/blur/flatten honor it. The `.hand` tool pans the *view* only (`EditorView.viewPan`, never
  exported). Mouse-wheel zoom is a window-scoped `WheelZoomCatcher`.
- **Two bounds:** `contentBounds` (includes the live `draft`) drives drawing; `layoutBounds`
  (committed only) drives matte/gesture/scroll geometry so starting a draw outside the image
  doesn't shift the canvas mid-gesture. Both extend a draw-outside canvas back to the capture's
  **original aspect ratio** (`canvasBounds` → `expand(toRatio:)`).
- **Editor vs export look:** on screen the non-exported surround is a transparency `Checkerboard`;
  `FlatCanvas`'s white matte makes the same region export white.
- **Blur** obscures the composite beneath it via a `GraphicsContext` blur filter in
  `AnnotationLayer.drawBlur(_:below:)` — it does not erase what's under it. Its source is
  clipped to the blur rect grown by `blurSourceMargin` (3) blur radii, so the filter never
  processes the whole image per redraw. There is no
  pre-rendered pixelated layer: the old `ImageEffects.pixellate` → `pixelatedBase` →
  `AnnotationCanvas.pixelatedImage` chain was dead (the canvas stored the image and never drew
  it) and has been removed.
- **Inline text** uses an AppKit-backed `InlineTextField` (in `ToolGestureHandler`) that makes
  itself first responder on appear — SwiftUI `@FocusState` is unreliable in our custom window.

**Extensibility seams:** `AnnotationKind` and `Tool` are the single extension points — a new tool
is a `Tool`/`AnnotationKind` case + a draw arm in `AnnotationLayer.draw` + (if its geometry
differs) an arm in `EditorViewModel.updateDraft`. Non-drawing tools (`select`, `crop`, `hand`)
have a nil `annotationKind`. Tool keys resolve through `EditorShortcuts` against
`CaptureSettings.toolShortcuts`.

On the popup side, `PopupResult` is the single row type the list renders — adding a kind (e.g.
`.screenshot`, to browse captures in the popup) is one case + a switch arm in `PopupRow`,
`PreviewPane` and `PopupViewModel.confirmSelection`. `ClipKind`'s string column accepts new values
without migration, but exhaustive switches in `Paster`, `PreviewPane`, `PopupRow` and
`ClipboardSettings.retention(for:)`/`isKindEnabled(_:)` must each gain an arm.

### Keep awake

`KeepAwakeService` (`Core/`) is the only thing in the app that talks to IOKit power management;
`KeepAwakeSettings` holds the preferences and the `KeepAwakeDuration` enum (raw value = minutes,
`0` = indefinite). Two details are load-bearing and easy to "simplify" wrongly:

- The assertion is created with a **30 s timeout and re-created every 10 s**, not once for the
  whole duration. A long-lived assertion survives a crash or `kill -9` and pins the Mac awake with
  nothing left to release it; a self-expiring one drains within the timeout. The refresh interval
  must stay *below* the timeout so consecutive assertions overlap. The refresh timer runs on
  `.common` so it keeps firing while a menu is open.
- The countdown is an **absolute `Date` deadline**, not a decrementing counter — run-loop timers
  don't advance while the Mac is asleep, so `NSWorkspace.didWakeNotification` settles up against
  the wall clock. `willSleep` (honouring `deactivateOnManualSleep`) and the session-resign/become
  pair (fast user switching drops the assertion) are handled alongside it.

`isActive` is the service's only stored `@Published` property; `remaining` is derived from the
deadline on read. `MenuBarController` observes the service for the status item's tint, and the
menu's status line is read at open time, so a value that changed every second would repaint the
menu bar item continuously for nothing. Instead the object republishes **once a minute** while
counting down, and
`format(remaining:)` hides seconds above a minute — the two granularities are matched on purpose,
so the menu is never visibly stale. Anything wanting a per-second countdown polls `remaining`
itself, as `KeepAwakePane` does. `KeepAwakeDuration` carries a
`#if DEBUG` **1-minute** case so the expiry path can be exercised without a five-minute wait.

Assertion type follows `allowDisplaySleep`: `kIOPMAssertPreventUserIdleDisplaySleep` normally,
`kIOPMAssertPreventUserIdleSystemSleep` when the user lets the screen go dark. The service
subscribes to that setting so flipping it re-asserts immediately instead of at the next refresh.
Verify a change with `pmset -g assertions` — and check again 30 s later, or you have only proven
the *first* assertion was created.

### Calendar & menu bar

`MenuBarController` (`App/App/`) owns the status item; `CalendarSettings` holds the preferences and
`CalendarEventsService` (`Core/`) is the only thing in the app that talks to EventKit. The pure
halves — `CalendarGrid` (month geometry) and `MenuBarDateText` (the bar label) — are `nonisolated
static` and covered by `AppTests/CalendarTests.swift`; the EventKit and `NSStatusItem` halves need
a real grant and a running UI and are verified by hand.

Things that are load-bearing and easy to undo:

- **Hosting SwiftUI in an `NSMenuItem` works, with one catch.** Clicks reach SwiftUI buttons and
  the view re-renders while the menu is open, but **`NSMenu` tracking runs its own event loop that
  never drains the main dispatch queue** — anything scheduled with `DispatchQueue.main.asyncAfter`
  sits until the menu closes. Run-loop `Timer`s in `.common` mode do fire. The hosting view is also
  **flipped** (y grows down), unlike a plain `NSView`.
- **The grid is always six rows** (`CalendarGrid.rows`). Five would be enough for some months, but
  a grid that changed height would resize the menu while paging. For the same reason
  `sizeCalendarItem()` runs before the menu opens: a menu takes an item's height from its view's
  frame once and never re-measures.
- **The calendar sets the menu's width.** Its cells are sized so the item (~208 pt) comes out wider
  than the widest text row, so the grid fills the menu instead of floating in it — a menu is as wide
  as its widest item and there is no way to ask it for that width before it opens, so this is the
  only way round. Shrink the cells and a text row takes over: the hosted view carries
  `autoresizingMask = [.width]` and a **fixed-width** SwiftUI root for exactly that case, so AppKit
  widens the view and the calendar sits centred in it rather than pinned to the left edge.
- **Events are real `NSMenuItem`s**, not more SwiftUI, so the menu sizes itself to however many
  there are and the rows highlight natively. They are *enabled* with no action — disabled rows
  render too faint for what is the section's actual content. Changing the selected day swaps just
  `eventItemRange` in the live menu. Without the grant there are **no rows at all** — no "grant
  access" row either: permissions live in the Permissions pane, and that row was the menu's widest
  item, so a temporary state was setting the width of the whole menu.
- **The `EKEventStore` is created lazily and only once access is granted.** Instantiating and
  querying one is what raises the system prompt, and the prompt belongs to the Permissions pane.
- **The menu is forced opaque** (`makeMenuWindowsOpaque()`): `NSPopupMenuWindow` is translucent by
  default, which makes a calendar grid hard to read over a busy desktop. Setting the window's
  `isOpaque`/`backgroundColor` is the *whole* fix. It treats **every** open menu window
  (`NSApp.windows` filtered by class name), because each submenu is its own window, and it must run
  when the window actually exists — **not** in `menuWillOpen`, which fires before AppKit has put
  the item views in a window. The hooks are `MenuHostingView.viewDidMoveToWindow` for the root menu
  and a zero-delay `.common` `Timer` from `menuWillOpen` for the submenus.
  **Never touch the window's `NSVisualEffectView`s.** There is no backdrop one to flatten: the only
  effect view in the tree is the highlight behind the selected row, and it reports
  `material == .menu`, not `.selection`, so it can't be filtered out by material either. Forcing
  its blending mode turns the accent-coloured selection flat grey while AppKit keeps drawing the
  label white on top — the exact "barely readable" bug this replaced.
- **The submenus share this delegate** purely so that `menuWillOpen` fires for their windows —
  which is why `menuNeedsUpdate(_:)` opens with a `guard menu === self.menu`, or a submenu would be
  refilled with the root menu's items.
- **The day number refreshes off an absolute deadline** — a timer armed on the next midnight, plus
  `.NSCalendarDayChanged`, `.NSSystemClockDidChange` and `didWakeNotification`. Same trap as Keep
  Awake: run-loop timers don't advance while the Mac sleeps. Never poll per second.
- **The date glyph is state-independent** (`MenuBarDateIcon`): a filled rounded square with the day
  number knocked out of it, and nothing else. It is an 18×19 pt page (by default — the height is the user's
  `CalendarSettings.menuBarGlyphHeight`, 12–20 pt, which the bandwidth badge's box shares; the
  *Menu bar size* slider appears in both the Calendar and Network panes) in the full 22 pt bar, with
  slightly **condensed** bold digits (`MenuBarDateIcon.digitFont`, shared with the bandwidth badge) so the
  number runs tall at the width the page allows. It does **not** signal Keep Awake — the glyph has
  no room for a badge beside a two-digit number, and the state cannot be a colour either, since a
  template image only has an alpha channel. Keep Awake is reported by the menu's own line instead;
  switching the date off restores the app glyph *and* its `MenuBarIcon`/`MenuBarIconAwake` swap.
  The number is sized and placed by measuring **ink** (`CTLineGetBoundsWithOptions` with
  `.useGlyphPathBounds`), not the line box: the box carries ascender, descender and leading the
  digits never fill, so centring on it leaves the number sitting visibly high, and fitting on
  advance width rather than ink makes it a size smaller than the system glyphs beside it. The fit
  is measured once against **two** digits so every day renders at the same size and the bar doesn't
  resize on the 10th.
- **The month is framed, not just tinted** — `MonthOutlineShape` strokes a rounded staircase around
  exactly the anchor month's cells, so the borrowed neighbour days fall outside it. Its corners come
  from `CalendarGrid.monthSpan` (the in-month days are contiguous, so a range is the whole shape)
  and are walked with `addArc(tangent1End:tangent2End:radius:)`, which rounds the two *concave*
  steps just like the convex corners. Both halves are `nonisolated static` and covered by
  `AppTests/CalendarTests.swift`. The week rows carry **zero spacing** for this: the shape derives
  every corner from `row * cell.height`, and a gap between rows would put its steps in the wrong
  place.
- `CalendarSettings.hiddenCalendarIDs` stores the calendars to **hide**, not to show, so one
  subscribed to later appears by default instead of silently going missing.
- **The hourly chime** (`HourlyChimeService`, `Core/`) is the app's only CoreAudio caller (the
  other sound, fast-append's optional "Purr", is a plain `NSSound` on the effects device). Same absolute-deadline discipline as the day rollover: a one-shot timer armed
  on the top of the coming hour (at second **1**, so an early fire can't read the previous hour),
  re-armed after every fire and on `.NSSystemClockDidChange`/`didWakeNotification` — never a
  repeating one-hour timer, which drifts away from the hour with each sleep. A fire outside the
  active hours is a silent no-op, not a stopped schedule. The played `NSSound` is **retained in a
  property** (`play()` returns immediately, a local would be released mid-beep) and its
  `playbackDeviceIdentifier` is set to the current default output device, looked up via CoreAudio
  — left alone, `NSSound` follows "Play sound effects through", which is often not the device the
  user is listening to. `MUKKER_CHIME_EVERY_MINUTE=1` (DEBUG) moves the schedule to the top of
  every minute so it can be exercised without waiting an hour.

### Bandwidth monitor

`NetworkCounters` (`Core/`) is the only thing that talks to the routing sysctl and
SystemConfiguration; `BandwidthService` samples it on a timer, publishes the combined `rate` and
credits every byte to `BandwidthUsageStore`; `BandwidthSettings` holds the switches, the periods
and `refreshInterval`. The pure halves — `BandwidthFormat`, `NetworkCounters.delta`, the store's
`totals`/`pruned` — are covered by `AppTests/BandwidthTests.swift`.

- **Counters come from `NET_RT_IFLIST2` (`if_data64`), never `getifaddrs`.** The latter's
  `if_data` is 32-bit and wraps every 4 GB. A counter that goes backwards was reset and counts in
  full (`delta(previous:current:)`), never underflows.
- **Only interfaces `SCNetworkInterfaceCopyAll` lists are counted.** That excludes `lo0`, `awdl`,
  `llw` and VPN `utun`s — tunnel traffic also crosses the physical interface, so counting both
  doubles it. SystemConfiguration *does* list the Thunderbolt Bridge (`bridge0`), so bridges are
  skipped by type (`"Bridge"` — the constant is private) for the same reason. The list is re-read
  every 15 s and on menu open, so a new adapter appears. Display names are persisted
  (`BandwidthUsageStore.knownNames`) because totals outlive the hardware: SystemConfiguration only
  names what is attached now, and an unplugged dock's row would otherwise read `en6`.
- **The rate is averaged over the whole interval** (5 s default, 1–30 s), measured on
  `systemUptime`. That clock stops during sleep, so a wake re-baselines the *rate* while still
  crediting the bytes — otherwise Power Nap traffic lands in one interval as a spike. The timer is
  on `.common` so the badge and the open Network submenu keep updating while a menu tracks.
- **Totals are accumulated, not read.** Kernel counters reset at boot and carry no timestamps, so
  per-day totals (`[day: [bsdName: counters]]`, JSON in `UserDefaults`, 62 days kept) are summed
  from deltas, flushed once a minute and in `applicationWillTerminate`. Traffic while the app isn't
  running is not counted; the first sample after launch is a baseline only.
- **The badge is part of the status item's *image*, not its title** (`MenuBarBandwidthBadge`): a
  filled rounded box with the readout knocked out via `.destinationOut`, composed to the left of the
  date/app glyph as one template image, so it inverts like the date glyph. Each figure is
  right-aligned in a **fixed column** measured against `↓888`/`↑888` and the widest unit, so the
  item never changes width or shifts internally. `BandwidthFormat` keeps numbers to three digits
  (one decimal below 10) and picks one unit from the larger rate — keep both halves in step.
- The Network rows are real `NSMenuItem`s aligned with right-aligned `NSTextTab`s; the primary
  interface (`State:/Network/Global/IPv4` → `PrimaryInterface`) gets the native checkmark. While
  the submenu is open their titles are rewritten on each sample.

### Mouse battery

`RazerBattery` (`Core/`) is the only thing in the app that talks to a USB device; it is a Swift port
of librazermacos's battery read and nothing else. `MouseBatteryService` is its only caller and
`MouseBatterySettings` holds the switch (on by default) and `lowThreshold` (15 by default, one of
`thresholdChoices`, 5–40 — capped so the orange <50% band always exists). The pure halves —
report layout/CRC, `parse`, `percent(fromRaw:)`, the colour `band(for:threshold:)` and
`isLow(threshold:)` — are covered
by `AppTests/RazerBatteryTests.swift`; the USB half is verified by hand with a mouse attached.

- **Protocol.** A 90-byte report (`status, transaction_id, remaining_packets(2), protocol_type,
  data_size, class, id, args[80], crc, reserved`, crc = XOR of bytes 2..<88). Battery is class
  `0x07` id `0x80`, charging `0x07`/`0x84`; the answer is `args[1]`, battery on a 0–255 scale. A
  response counts only if it echoes class+id with status `0x02`; `0x01` busy / `0x04` timeout mean
  the mouse is asleep or out of range, which keeps the last percentage and says so.
- **Transport is a control transfer on the default pipe** (`IOUSBDeviceInterface.DeviceRequest`:
  SET_REPORT `0x21/0x09`, wait **60 ms**, GET_REPORT `0xA1/0x01`, `wValue 0x0300`, `wIndex 0`) —
  the same path razer-macos uses. It needs no `USBDeviceOpen` and no TCC grant; opening the HID
  interface instead could require Input Monitoring. The CFPlugIn UUIDs are C macros Swift doesn't
  import, so they are spelled out in `DeviceInterface`.
- **Transaction ID** differs by model (`0xFF` in librazermacos for the Viper Ultimate, `0x1F` in
  openrazer for newer Vipers): both are tried and the one that answered is remembered per product.
- **Supported products** are one table (`RazerBattery.supportedModels`, VID `0x1532`, both the
  wired and receiver product ID of each wireless Viper); adding a model is one line — check the ID
  with `ioreg -p IOUSB -l | grep -A3 Razer`.
- **Reads run on a serial background queue** (each round trip sleeps 60 ms) and come back via
  `RunLoop.main.perform(inModes: [.common])` so an open menu sees them. Polled every **5 min** on a
  `.common` timer so the warning row is current when `buildItems()` runs, plus on every root-menu
  open, on wake, and from the submenu's Refresh. The menu observes `$reading` **synchronously**
  (like `$rate`) and fills the open submenu from the emitted value.
- `MUKKER_MOUSE_BATTERY=<n>` (DEBUG) fakes a reading of *n*% so the warning row can be
  screenshotted without a flat mouse.

### Translate

`TranslationService` (`Core/`) is the only thing in the app that spawns a process;
`TranslationSettings` holds the switch, the backend (`TranslationBackend`: `.codex` default,
`.claude`) and a path override and model **per backend**; `TranslationPanelController` +
`TranslationView` (`Features/Translation/`) are the floating result panel. The pure halves — prompt,
argument lists, executable resolution, environment, error mapping, `latestTextItem` — are
`nonisolated static` and covered by `AppTests/TranslationTests.swift`, as is `source(selection:
history:characterLimit:)`, the selection-vs-history decision; the child process, the panel and the
AX selection read are verified by hand (`MUKKER_TRANSLATE=en|hu|de`).

- **The source is the focused app's selection, else the clipboard history — never
  `NSPasteboard.general`.** `SelectedTextReader` (`Core/`) reads the selection through AX:
  system-wide `kAXFocusedUIElementAttribute` → `kAXSelectedText`, then
  `kAXSelectedTextRange` + `kAXStringForRangeParameterizedAttribute`, then WebKit's
  `AXSelectedTextMarkerRange` + `AXStringForTextMarkerRange` walking up to the `AXWebArea`. It
  follows `WindowTiler`'s rules (system-wide element, 0.5 s messaging timeout, stop asking an app
  that timed out, skip our own pid — the main thread can't answer its own AX request) and never
  prompts: no grant means history. **There is no simulated-⌘C fallback, deliberately**: the
  copied selection would sit on the general pasteboard where other clipboard managers and
  Universal Clipboard see it, restoring a snapshot can't bring back promised/lazy types, and the
  synthetic ⌘C would reach `FastAppendService`'s global monitor. Apps that don't expose a
  selection over AX (some terminals) and secure fields therefore get the history entry. A blank
  selection is no selection; a selection from an app in `ClipboardSettings.ignoredBundleIDs` is
  dropped, as history would drop its copy; one longer than `maxClipSize.characterLimit` is
  refused with a message rather than swapped for history. Once read, the selection **is** written
  to the pasteboard by `TranslationService.copy` (`copiesSelection`, on by default — the user
  asked for it), so it lands in history before its translation; still never via a synthetic ⌘C.
- **The automatic target** (`translateAutoCombo`, a nil `TranslationLanguage` through
  `TranslationPanelController.show` and the service) is resolved only once the text is known:
  `TranslationSourceLanguage.detect` (NaturalLanguage, on the Mac, en/de/hu or `.other`) →
  `TranslationSettings.defaultTargets` (Translate pane, *Default target*). Before the text is known
  — waiting on a Chromium tree, or a failure — the `.other` target stands in. `MUKKER_TRANSLATE=auto`
  exercises it.
- **Chromium and Electron apps build their AX tree only when asked** — until then the
  system-wide element reports no focused element. `read()` recognises them by bundle (Electron's
  or CEF's framework, or a `<Name> Framework.framework/Helpers`), sets `AXManualAccessibility`
  (Electron) and, when that is refused, `AXEnhancedUserInterface` (the only switch Chrome honours —
  it answers the set with an error yet builds the tree), and returns `.waking(pid:)`. The tree
  takes ~2 s in a fresh Chrome, so it is **polled, never waited for**: `TranslationService` shows
  "Reading the selection…" and asks `readFocused(inApp:)` every 150 ms on a `.common` timer for up
  to 3 s, then falls back to history. It asks the *app's* element, whose focus and selection
  survive our panel taking key. `WindowTiler` switches `AXEnhancedUserInterface` off around a move
  and back on after, since an app with it on animates AX moves.
- **The selection is read before the panel shows** (`TranslationPanelController.show`, right after
  the toggle check, before `present()`): showing and activating moves focus away from the
  element. The menu items take the same path — a status menu doesn't activate the app, so the
  focused element is still the user's.
- History already honours the capture policy (ignored apps, concealed/transient items), so a
  password that was never recorded can never be sent by a stray hotkey. "Latest" is the newest
  **text** item by `effectiveTimestamp`, not `items.first` — pinned items sort first. Full text
  comes from `ClipboardCache.fullText(for:)` (the cache strips text above 3 KB). The panel header
  shows `TranslationService.origin` (*from Selection* / *from Clipboard*); the other-language
  button keeps it.
- **Both CLIs get the text on stdin and their arguments as an array** — never a shell string, so
  there is no argument-length limit and no quoting. Codex: `exec --skip-git-repo-check --sandbox
  read-only --ephemeral --color never --output-last-message <file> [-m model] -`, the answer read
  from that file (stdout is a session transcript). Claude: `-p --output-format text --tools ""
  --strict-mcp-config --disable-slash-commands --no-session-persistence --system-prompt <rules>
  [--model model]`, the answer read from stdout. **Not `--bare`**, which can bypass the
  subscription login. The flag sets were verified against codex-cli 0.169.0 and Claude Code
  2.1.325; re-check them with `--help` when a CLI update breaks a run.
- **The clipboard text is fenced and declared to be data** in the prompt, and the child runs in an
  empty throwaway directory with no tools (Claude) or a read-only sandbox (Codex): clipboard
  content is arbitrary and may read like an instruction.
- **A GUI app has no shell PATH**, so executables are probed at fixed install locations
  (`TranslationBackend.defaultCandidates`) and the child's PATH gets Homebrew's bin directories
  prepended. A non-empty path override that does not exist is "not found", never a silent
  fallback. `environment(from:)` also drops `CLAUDECODE`/`CLAUDE_CODE_*`, which are present when
  the app is started by `make run` from inside a Claude Code session.
- **Codex echoes the whole prompt to stderr**, so stderr is scrubbed of the input before it is
  matched for "not signed in" or shown — otherwise the user's own text could trigger the hint.
- **Results carry a generation token**; a newer request or a cancel supersedes a late answer. The
  child is stopped with SIGTERM, then SIGKILL after 3 s, and stdin is written with
  `F_SETNOSIGPIPE` so a CLI that exits early cannot kill the app. Timeout is 60 s.
- **The copy deliberately does not call `suppressNextChange()`**: the translation lands in history
  like any other copy. That also makes it the newest entry, which is why the panel's
  "Translate to <other language>" button re-sends the *original* held in the state.
- **The panel does not close on losing focus** (unlike the popup) — the user reads it while
  working elsewhere. It closes on Esc, ⌘W, Close, or the same language's hotkey again; the other
  language's hotkey re-translates. **The source is editable** (`TranslationService.draft`): text
  typed or pasted into it makes `isDraftEdited` true, and then Esc only beeps and either hotkey
  translates the draft — only ⌘W/Close discard it. Esc and ⌘↩ are taken in
  `TranslationPanel.sendEvent` before the text view sees them (it would turn Esc into `complete:`
  and let ⌘↩ both fire a button shortcut and insert a newline). Size comes from
  `TranslationSettings.panelWidth/Height` (Translate pane, applied live; the borderless panel is
  `.resizable` and an edge drag writes back to them — the hosting view has `sizingOptions = []`); the header is the drag
  handle and a user drag is remembered (`panelTopLeft`), our own placement is not. Its optional
  border mirrors the popup bezel (on, orange, 7 pt by default) but has its own keys in
  `TranslationSettings`. It captures
  the frontmost app before activating and hands focus back on close, as the popup does.
- Never log the text — `Log.translate` records the source used (selection/history, or why no
  selection was read), lengths and exit status only.

### Dictation

`DictationService` (`Core/`) is the coordinator; `DictationKeyMonitor` turns the fn/right-⌥ key
into press/release events and `DictationPressMachine` (pure, tested) turns those into
start/stop/cancel for the activation mode; `DictationRecorder` captures the mic; `TranscriptionEngine`
is the **only importer of `TranscribeCpp`**; `DictationModelStore` downloads; `DictationSettings`
holds the prefs; `DictationOverlayController` + `DictationPane` (`Features/`) are the UI. The pure
halves — the press machine, `DictationLanguagePlan`, the catalog, `sha256(of:)`, `finalText`, the
settings — are covered by `AppTests/DictationTests.swift`; the mic, key monitor and model are
verified by hand (`MUKKER_DICTATE_FILE`).

- **Library validation is off only for ad-hoc builds** (`com.apple.security.cs.disable-library-validation`
  in `App/Resources/App.entitlements`). An ad-hoc `CTranscribe.framework` has no Team ID, and the
  hardened runtime then refuses to map it — 1.4.0 aborted at launch from `/Applications` for exactly
  that. Developer ID builds (releases) use `App.DeveloperID.entitlements` without it, because the
  framework is re-signed with the app's Team ID. **Launch the `make dmg` build** (not just
  `make build`) after touching signing.
- **The engine is vendored.** `Vendor/TranscribeCpp` is a local SwiftPM package: the upstream
  Swift wrapper copied verbatim from a transcribe.cpp tag, plus a remote `binaryTarget` (the
  release's `TranscribeCpp.xcframework.zip`, a dynamic framework embedded in the app) with its
  checksum. **Upgrade both halves from the same tag** — the wrapper checks the native ABI.
- **Models are pinned.** `DictationCatalog` lists Hugging Face repo + full commit + file + size +
  SHA-256 (Q8_0 quants from `handy-computer/*-gguf`). Downloads go to
  `AppPaths.modelsDirectory` as `.partial`, are hashed off main, and only then renamed into place
  — so "file exists" means "file verified". Change commit and hash together, never `main`.
- **Parakeet ignores a language hint** ("accepted but does not change the output"), so the
  language settings only drive models with `honoursLanguage` (Whisper). For those, *Automatic*
  runs the VoxLingua107 detector (`DictationCatalog.languageDetector`, downloaded with any
  Whisper model) restricted to the preferred languages, and passes its answer as the hint; a clip
  under 0.5 s falls back to the first preferred language. The UI offers **only English, German and
  Hungarian** — on purpose, per the user.
- **fn alone can't be a Carbon hotkey.** `DictationKeyMonitor` uses global + local `NSEvent`
  monitors (`flagsChanged` for key 63 = fn, 61 = right ⌥; any `keyDown` or other modifier while it
  is held is an *interrupt* → the recording is cancelled, so fn+arrow / fn+F-keys still work).
  Listen-only: macOS's own 🌐 action still fires, hence the pane's "Press 🌐 key to → Do Nothing"
  hint. The `.combo` trigger is an ordinary `HotKeyManager.Action` with a `releaseHandler`
  (key-up), registered only while `trigger == .combo`.
- **Audio stays in memory**: a fresh `AVAudioEngine` per recording (the device is set via
  `kAudioOutputUnitProperty_CurrentDevice` *before* the input format is read), converted to 16 kHz
  mono Float32; capped at 5 min; under 0.3 s is discarded. Native work runs on one serial queue and
  results return via `RunLoop.main.perform(inModes: [.common])`. The model is pre-warmed on key-down
  and unloaded after `unloadDelay`. **Never log the transcript** — lengths, timings and language
  only (`MUKKER_DICTATE_FILE`'s stdout is the sole exception, DEBUG only).
- **The paste deliberately does not call `suppressNextChange()`** — the text stays on the clipboard
  and in history (the user asked for that), so a misdirected paste is never lost.
- **Per-language shortcuts** (opt-in, `languageShortcutsEnabled`, ⌃⌥E/G/H by default) start a
  recording with `DictationService.press(language:)`; that language is remembered for the one
  recording (`forcedLanguage`) and passed to `DictationLanguagePlan.plan(…, forced:)`. They are
  registered only while dictation + the opt-in are on and the model `honoursLanguage`.
- Feedback: the start/stop/paste cues are bundled WAVs (`App/Resources/Sounds`, generated by
  `scripts/make-sounds.py` and shared with the Windows port; system `Tink`/`Pop` only if missing) on the default output device (as the
  chime), the pill is a click-through non-activating panel, and `MenuBarController` tints the
  status button red from the emitted `$state`.

### Window tiling

`WindowTiler` (`Core/`) is the only thing in the app that *moves* anything through `AXUIElement`
(`SelectedTextReader` only reads a selection, under the same rules);
`WindowTilingSettings` holds the on/off switch and the `gap`. Four details are load-bearing:

- **AX and Cocoa disagree about which way is up.** AX window geometry is top-left-origin with Y
  growing *down*, anchored at the top-left of the primary display; `NSScreen.frame`/`visibleFrame`
  is bottom-left-origin with Y growing up. Everything crossing that boundary goes through
  `axRect(fromCocoa:primaryHeight:)` / `cocoaRect(fromAX:primaryHeight:)`, and `primaryHeight` must
  come from `NSScreen.screens.first` — the physical menu-bar display. `NSScreen.main` follows
  keyboard focus and silently gives the wrong answer the moment a second display is attached.
- **Position and size are written twice**, in the order position → size → position → size. Many
  apps clamp a requested size against the window's *current* screen and position, so a single pass
  lands short whenever the move crosses displays or grows the window.
- **`AXUIElementSetMessagingTimeout(app, 0.5)`.** AX calls into a hung app block for six seconds by
  default, which would freeze the main thread — and the menu bar — on every press. Nothing on the
  tile path sleeps, animates or waits for an app to activate: the move is meant to be instant.
- **The default Top/Bottom shortcuts are deliberately inverted** — top is ⌃⌘↓ and bottom is ⌃⌘↑,
  matching what the user asked for. Both the constants and the tests say so; don't "fix" them.

`tile(_:)` finds its target through the **system-wide** AX element
(`AXUIElementCreateSystemWide()` → `kAXFocusedApplicationAttribute` → `kAXFocusedWindow`), not
`NSWorkspace.shared.frontmostApplication` — the workspace answer is not trustworthy from an
`LSUIElement` accessory process and was observed reporting `com.apple.loginwindow` while a normal
app plainly had focus. The workspace is kept only as a fallback. Everything else that can go wrong — no focused window, a natively
full-screen window, a fixed-size panel that refuses the new size — is a `Log.window` line, not an
alert. The pure geometry is `nonisolated static` so `AppTests/WindowTilerTests.swift` can cover it
without a real window or a permission grant; the AX half is verified by hand.

## Conventions

- **Concurrency:** `SWIFT_STRICT_CONCURRENCY: minimal`. UI/coordinator classes are `@MainActor`;
  background polling lives in `ClipboardMonitor` (RunLoop timer on `.common`).
- **No Dock icon.** `Info.plist` sets `LSUIElement=true`; activation policy is `.accessory`.
  Tests, screenshots and `osascript` are the only ways to interact when running headless — plus
  `#if DEBUG` env hooks in `AppDelegate`: `MUKKER_OPEN_MENU=1` (pops the menu open so it can be
  screenshotted), `MUKKER_DUMP_MENU=1` (prints the whole menu tree and exits),
  `MUKKER_OPEN_EDITOR=1` (the editor on a sample canvas), `MUKKER_OPEN_SETTINGS=<tab>` (Settings
  on a `SettingsTab` raw value, e.g. `network`), `MUKKER_OPEN_POPUP=1`, `MUKKER_MOUSE_BATTERY=<percent>` (a fake mouse reading), `MUKKER_TRANSLATE=en|hu|de` (the translate panel on
  the newest history entry — it really sends that entry to the selected CLI) and
  `MUKKER_DICTATE_FILE=<audio file>` (transcribes the file with the selected model and prints the
  result to stdout — the engine without a microphone; `say -v Anna -o de.aiff "…"` makes input), which exist because
  there is no other way to reach those surfaces without a human clicking.
- **README screenshots** (`docs/screenshots/`) are taken from a demo run that never shows real
  data: `CFFIXED_USER_HOME=<scratch dir>` gives the app an empty database to seed with sample
  snippets/clips (UserDefaults are *not* redirected by it), and launch arguments override settings
  for that run without writing them — e.g. `-saveDirectory /Users/you/Desktop`,
  `-enableDebugMenu NO`, `-bandwidth.dailyTotals '<hex JSON>'`. A run fed sample bandwidth totals
  must be killed with `kill -9` inside a minute, before the store flushes them over the real ones.
  Window shots: `screencapture -o -l <CGWindowID>`.
- **Windows are app-owned `NSWindow`/`NSPanel`s** hosting SwiftUI via `NSHostingView`. Snippets
  Manager and Settings are created in `AppDelegate` (`openSnippetsManager()` / `openSettings()`),
  not SwiftUI `WindowGroup`/`Settings` scenes — there is intentionally no `Settings { }` scene.
- **AppKit ↔ SwiftUI bridges** live next to the views that need them (`PopupSearchField`,
  `KeyEventCatcher`, `ShortcutRecorderField`, `InlineTextField`). Follow these patterns rather than
  fighting SwiftUI.
- **Logging:** use `Log.<category>` from `Support/Logger.swift` (categories: `app`, `hotkey`,
  `keepAwake`, `window`, `calendar`, `network`, `mouse`, `translate`, `dictation`, `clipboard`, `snippets`, `db`, `paste`, `capture`, `editor`,
  `export`). View with
  `log show --predicate 'subsystem == "com.mukker.Mukker"' --info --last 1m` (the subsystem is the
  bundle ID).
- **Code signing:** local and Debug builds are ad-hoc (`CODE_SIGN_IDENTITY: "-"`). **Releases are
  Developer ID signed and notarized** (Sedge GmbH, team `247R6BS6C4`, since 1.6.2).
  `scripts/build-dmg.sh` switches on `DEVELOPER_ID_IDENTITY` + `DEVELOPMENT_TEAM` (hardened runtime,
  timestamp, `ENTITLEMENTS_VARIANT=.DeveloperID`, `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` — Apple's
  notary rejects `get-task-allow`) and notarizes + staples when `NOTARY_PROFILE` (local keychain
  profile `mukker`) or `NOTARY_KEY_PATH`/`NOTARY_KEY_ID`/`NOTARY_ISSUER` (CI) is set. Pass these as
  environment variables, never edit `project.yml` for them: a command-line build setting applies to
  every SwiftPM target too, which is why the entitlements file is picked by a variable only the app
  target reads. CI imports the certificate from the `DEVELOPER_ID_CERT_P12`/`_PASSWORD`,
  `APPLE_TEAM_ID` and `NOTARY_API_KEY_P8`/`_ID`/`_ISSUER` secrets; without them the workflow falls
  back to ad-hoc. Changing the signing identity resets TCC grants (Accessibility, Screen Recording,
  Microphone, Calendar). Never commit `.p8`/`.p12`/`.cer` files (they are git-ignored).
- **Always work on a feature branch.** Never commit directly to `main`. Create **one** branch off
  `main` and keep using it for a working session — don't spin up a branch per request.
- **Commit regularly.** After every confirmed-working feature, make a focused commit.
- **Releases are automated — never build/upload the DMG yourself.**
  `.github/workflows/release.yml` triggers on a pushed `v*` tag, runs `make dmg`, and publishes the
  GitHub release with the DMG + SHA-256. **The release notes are that version's `CHANGELOG.md`
  section** (`## [X.Y.Z] - date`) — every release must list its changes, and the workflow fails
  before publishing if the section is missing. To cut a release: bump `CFBundleShortVersionString`/
  `CFBundleVersion` in `project.yml`, update `CHANGELOG.md`, commit, then
  `git tag vX.Y.Z && git push origin vX.Y.Z`. **This repo doubles as its own Homebrew tap**:
  `Casks/mukker.rb` is the live cask (no quarantine workaround: releases are notarized), and the release workflow rewrites its `version`/`sha256` and pushes that back to
  `main` — so never hand-edit those two lines. Because the repo is not named `homebrew-*`, users
  tap it with the two-argument form:
  `brew tap miklos-szel/mukker https://github.com/miklos-szel/mukker`.
- Do **not** reference the inspiration apps by name anywhere in the code or UI.

# Changelog

All notable changes to Mukker are documented here. The format loosely follows
[Keep a Changelog](https://keepachangelog.com/).

## [1.7.1] - 2026-12-19

### Fixed
- **Pasting from the popup works in every app again.** In 1.7.0, pressing Enter on a history item
  or snippet only copied it when the app did not report its focused text field, as browsers such as
  Brave and Chrome and Electron apps often don't. Dictation into those apps is fixed too.
- The popup waits up to half a second for a slow app to come back to the front before it gives up.
- The popup's history list has its softer text colors and colored stars back. 1.7.0 drew everything
  in solid black on the default white background, which made the list look bold.

## [1.7.0] - 2026-12-16

### Changed
- Translation asks before using clipboard history when the selection is unavailable or the source
  is excluded. Confirm the first request to each provider before sending text.
- The clipboard popup and dictation check the destination and clipboard again before pasting.
  If a paste is skipped, a short message explains why.
- Clipboard settings show the number and size of stored items. With Forever History enabled,
  choose whether to archive text when clearing history. Pinned items and existing archives stay.
- Scrolling capture shows progress. Press Esc to finish early. Wide captures may stop before the
  selected height to keep the output bitmap within 256 MiB.
- The Windows port advances to 0.2.0 with the same privacy, search and capture improvements.

### Fixed
- Search and browse the full retained clipboard history on macOS, including long text beyond the
  preview. The popup distinguishes empty history from an unsuccessful search.
- Clipboard processing and expiry run in the background. Reducing the history limit on macOS
  now triggers cleanup without waiting for another copy.
- Popup shortcuts, row activation with VoiceOver, Reduce Motion and custom background contrast
  are improved.

## [1.6.2] - 2026-12-15

### Changed
- **Signed with a Developer ID and notarized by Apple.** Releases are no longer ad-hoc signed, so
  Gatekeeper opens the DMG without the right-click → **Open** workaround, and the hardened runtime
  no longer needs the library-validation opt-out. Your bundle ID, settings and history are
  unchanged, but macOS sees a new signing identity: **re-grant Accessibility, Screen Recording,
  Microphone and Calendar access once** after updating.

## [1.6.1] - 2026-12-07

### Added
- **Translation panel font size (macOS).** Set the translation text size (`11–28 pt`, default `14 pt`)
  in **Settings → Translate → Panel**, or adjust it live inside the translation panel with
  **⌘+** / **⌘−** and reset with **⌘0**.
- **Windows: translate to a default language and copy the selection.** The Windows version gains
  the default-language shortcut (**Ctrl+Shift+T**; Hungarian from English and German, German from
  Hungarian, set in **Settings → Translate → Default target**), and a translated selection is
  copied to the clipboard too, as on the Mac.

### Changed
- **Left sidebar navigation in Settings (macOS).** Replaced the crowded 12-tab top bar with a native
  macOS left sidebar grouped into *Features* and *General*, with consistent slider widths and
  fixed-width monospaced readouts across every pane.
- **Fast Append cleans up the temporary copy.** Double-tapping **⌘C** to merge onto the previous
  text entry now removes the unmerged second-copy fragment from clipboard history so history stays
  clean, and no longer installs a global key monitor while Fast Append is turned off.
- **Smoother performance across clipboard, capture, dictation and settings.** Enabled SQLite WAL
  mode, batched cache updates, moved scrolling-capture stitching (with Accelerate SIMD matching),
  Forever History archiving, preview decoding and snippet imports off the main thread, eliminated
  idle bandwidth preference writes and stopped background Settings polling when the window is closed.

### Fixed
- **Clipboard, Snippets & Popup:** Fixed **⌘⇧V** plain-text paste on rich-text clips, prevented
  pasteboard clearing when a sidecar file is missing, stopped `Paster` and `ClipboardMonitor`
  re-entrancy races, fixed `⌘A` → `←` in the popup search field, added standard Edit/Window menu
  shortcuts (**⌘C/⌘V/⌘X/⌘A/⌘Z/⌘W**) in Settings and Snippets Manager, autosaved snippet edits on
  window close/quit, and hardened `.alfredsnippets` and HTML/CSS sanitization.
- **Capture & Annotation Editor:** Fixed area/scrolling capture overlap, prevented 1-row false
  matches at the bottom of scrolling captures, kept the magnifier loupe centered near screen edges,
  fixed editor tool shortcuts with Caps Lock on, wheel zoom attachment, resize handle cursors,
  pan reset on Fit/Crop, white-on-white text contrast, blur edge bleed and text undo grouping.
- **Dictation & Translate:** Fixed right **⌥** misfires on **⌘⌥E** and left/right Option
  distinction, audio-route interruption recovery, model unload after cancelled/short recordings,
  atomic model downloads, and translation timeout cleanup.
- **System Services & UI Polish:** Fixed Razer IOKit port leaks and CRC validation, CoreAudio
  device-name memory handling, Keep Awake expiry rescheduling after sleep, Calendar DST/timezone
  and outline clipping, hourly chime retain cycles, **⌘A** shortcut recording display, and bezel
  content insets in the Popup and Translate panels.

## [1.5.0] - 2026-11-27

### Added
- **Translate to a default language.** A fourth translate shortcut, **⌥⇧⌘E**, detects the text's
  language on your Mac and translates it into the target you chose for that language in
  **Settings → Translate → Default target** — by default Hungarian from English and German, and
  German from Hungarian.

### Changed
- **A translated selection is copied to the clipboard**, so the original lands in the history next
  to its translation. Switch it off with *Copy selected text to clipboard* in
  **Settings → Translate**.
- **Dictation starts with right ⌥ by default** instead of fn.

## [1.4.2] - 2026-11-25

### Added
- **Dictation in a chosen language with one shortcut.** Optional shortcuts for English, German
  and Hungarian (⌃⌥E, ⌃⌥G, ⌃⌥H; off by default, **Settings → Dictation**) dictate in that language
  whatever the Language setting says. They work with the Whisper models — Parakeet picks the
  language by itself.
- **Dictation on Windows.** The Windows version gains Dictation too: hold **Ctrl+Win**, speak, let
  go. Same models, languages and settings as on the Mac, transcribed on the PC (x64 build).

### Changed
- **Softer dictation sounds**: new gentle start and stop chimes, plus a quiet one when the text is
  pasted.
- **Keep Awake is the last submenu** in the menu bar menu.

## [1.4.1] - 2026-11-24

### Fixed
- **1.4.0 didn't start.** macOS refused to load the bundled speech-to-text engine into the
  ad-hoc-signed app ("different Team IDs") and the app quit at launch. The engine is now allowed
  to load, and the app starts normally with Dictation working.

## [1.4.0] - 2026-11-24

### Added
- **Dictation, on your Mac.** Hold **fn**, speak and let go: the text is typed into the app in
  front (and left on the clipboard and in the history). A short tap keeps listening until the next
  tap; push-to-talk only, tap-to-toggle only, right ⌥ or any custom shortcut are options. Esc
  cancels. Transcription runs locally on the GPU through transcribe.cpp — nothing is sent anywhere
  and audio is never written to disk. Models download once from Hugging Face and are verified
  against a checksum: **Whisper Large v3 Turbo** (default), **Parakeet Ultra** and **Whisper
  Small**. Choose English, German or Hungarian, or Automatic among the languages you tick; pick
  the microphone (with a level test), start/stop sounds and an on-screen *Listening /
  Transcribing* pill. The menu bar icon turns red while recording, and a *Dictation* submenu
  starts, stops and downloads. Everything is in the new **Settings → Dictation** tab; the
  Microphone permission joins **Settings → Permissions**.

### Changed
- **Screenshot file names have no spaces any more**: saved captures are named
  `scr_2026-11-24_09-41-12.png` (date and time, local) instead of `Mukker 2026-11-24 at 09.41.12.png`,
  and a second capture in the same second becomes `…_2.png`. Easier to use from Terminal and
  scripts. The Windows version names its captures the same way.

## [1.3.3] - 2026-11-16

### Added
- **Razer mouse battery.** With a wireless Razer Viper (Ultimate, V2 Pro, V3 Pro, Mini SE) or its
  receiver plugged in, the menu gains a *Mouse* submenu showing the battery as a coloured dot and
  a percentage, plus whether it is charging; below 15% (adjustable in Settings → Mouse) a warning
  heads the menu. Read directly over
  USB — no Razer software, no permissions. On by default; switch it off in Settings → Mouse.

## [1.3.2] - 2026-11-15

### Added
- **Translate into German.** German joins English and Hungarian: ⌃⌘E on the Mac and Ctrl+Shift+G
  on Windows (change either in Settings), also in the menu bar and tray menus. The translate panel
  now has one button per language — the current one highlighted, ⌘↩ / Ctrl+Enter repeats it — so
  re-translating into any of the three is one click. German text was already translatable *from*,
  since the source language is detected.
- **Windows version** in `windows/` (clipboard history and snippets, capture with annotation,
  translate), now kept in this repository. It gains the 1.3.1 translate panel: Chromium and
  Electron selections, an editable source text (Ctrl+Enter translates it), a movable and resizable
  panel that reopens where you left it, and an optional coloured border. Its tray icon is the
  Mukker icon — left click for translate, the clipboard popup and capture, right click for the
  Snippets Manager, Clear History, Settings and Quit; the calendar is left out, since Windows has
  its own.

### Fixed
- **Windows: scrolling capture no longer drops or repeats lines.** With Windows 11's smooth
  scrolling, frames could be grabbed mid-animation and the stitch lost its place after stepping
  back from an overshoot, so runs of lines went missing or appeared twice and seams were torn.
  Frames are now taken only once the view has settled, and every step is matched against the last
  stitched frame.

### Changed
- **New app icon**: the orange Mukker keys, shared with the Windows version. Both are drawn by
  `scripts/make-icons.py`, size by size, so the small sizes stay sharp.

## [1.3.1] - 2026-11-15

### Fixed
- **Translating a selection now works in Chrome and Electron apps.** Chromium-based browsers
  (Chrome, Brave, Edge, …) and Electron apps (VS Code, Slack, Obsidian, …) only expose what is
  selected once asked, so the shortcut used to fall back to the clipboard text there. Mukker now
  asks them; the first press in such an app shows "Reading the selection…" for a second or two.
  Window tiling is unaffected by the switch this needs.

### Added
- **Editable translation source.** The original text in the translate panel can be edited — type
  or paste more and press ⌘↩ (or a Translate button) to translate it. While it holds text you
  haven't translated yet, Esc no longer closes the panel (Close or ⌘W do) and the translate
  shortcuts translate that text.
- **Move and resize the translate panel.** Drag it by its header and resize it by its edges; it
  reopens where and as you left it. Width and height are also in **Settings → Translate → Panel**.
- **Optional border around the translate panel**, like the clipboard popup's bezel — on by
  default; color and width in **Settings → Translate → Panel**.

## [1.3.0] - 2026-11-15

### Added
- **Translate what you selected or just copied.** ⌘⇧E translates into English and ⌘⌥E into
  Hungarian (the source language is detected): the text selected in the frontmost app if there is
  any, otherwise the newest text in the clipboard history. A selection is read through the
  Accessibility permission without copying it, so it never lands on the clipboard or in history;
  apps that don't expose their selection (many Chromium-based browsers and Electron apps) get the
  clipboard text instead. The result appears in a
  small floating panel beside the original and is copied to the clipboard; a button redoes it in
  the other language. It works through a command-line tool signed in with your own subscription,
  so there is no API key: the **Codex CLI** for ChatGPT (the default) or the **Claude Code CLI**
  for Claude. Choose the engine, its model and path, and the two shortcuts in the new
  **Settings → Translate** tab; switching the feature off releases the shortcuts. Only your
  selection or text already in your history is sent, and only when you press a shortcut.
- **Name a snippet when you star a clip.** Picking a collection from the preview's star now asks
  for the snippet's name, prefilled with the clip's first line (selected, so Return accepts it).
  **New Collection** asks for the collection's name and the snippet's in one dialog, with Create
  disabled until the collection has a name. The star only flashes once the snippet is really
  saved, and a failure is shown instead of silently ignored.
- **Snippets Manager:** a new collection starts with its name ready to type; collections can be
  renamed and deleted from a right-click menu, snippets deleted the same way; Esc cancels a
  rename. Imports say how many snippets went into which collection and select it, exports confirm
  the file with **Show in Finder**, and an empty window or collection offers New Collection,
  Import… or New Snippet instead of blank columns. The icon-only buttons have tooltips.

### Changed
- **Settings → Clipboard has been redesigned** as one grouped page like the other tabs: switches
  instead of checkboxes, one row per kind of history item with its retention period beside it
  (greyed out while that kind is switched off), and explanations under each setting instead of
  scattered captions. The item limit can be typed as well as stepped, and **Clear History…**
  reports when it fails. Settings now use American spelling ("Behavior").
- **Global shortcuts need ⌘, ⌃ or ⌥.** The shortcut recorder no longer accepts a bare key or
  ⇧ + key, which would stop you typing that key in every app; it beeps and waits for a modifier
  (F1–F20 are still allowed on their own). A shortcut you recorded earlier without a modifier
  keeps working until you record a new one.
- Snippet and collection names are trimmed and capped at **100 characters**; clearing a name while
  renaming keeps the previous one instead of saving it blank.
- With **Keep file lists** switched off, copying files in Finder records nothing — it used to
  record the file's icon or name instead.
- Pasting an item from the history no longer records it again as a new copy; it just moves to the
  top when *Move items to top* is on. Pasted snippets still land in the history as before.
- Settings color wells are outlined, so a white color stays visible.
- Copying a large image no longer stalls the app: it is processed in the background, and history
  thumbnails and the preview are decoded at the size they are drawn.
- The popup opens faster and searches without re-reading every item on each keystroke; it refreshes
  once per open rather than once per change, and does no work while it is closed.
- Clearing out expired history only runs when a retention setting actually changes, and a new
  database index keeps the history list fast however long it gets.
- The editor's blur only processes the area around each blur, so drawing stays smooth on large
  captures.

### Fixed
- **Recording a new global shortcut takes effect immediately** — it used to re-register the
  shortcut it replaced. Switching window tiling on or off in Settings no longer works backwards.
- The shortcut recorder stops listening when you leave the field or the window, so it can no longer
  swallow keystrokes everywhere in the app.
- Switching the bandwidth monitor off and on again restarts it, and the menu bar badge shows the
  latest sample instead of lagging one behind (or sticking on an old non-zero rate).
- Changing *Allow display sleep* while Keep Awake is on applies straight away instead of after up
  to 10 seconds.
- Hiding a calendar in Settings removes its event dots from the month grid at once.
- **A saved screenshot never overwrites another.** Two saves in the same second get "… 2.png",
  "… 3.png" instead of replacing each other. When *After screenshot: Save* can't write the file,
  the capture opens in the editor with an explanation instead of being lost, and the editor's own
  save says why it failed.
- Items removed by the history limit disappear from the popup straight away; they used to stay
  listed and paste nothing.
- Image and rich-text files left behind by earlier versions with no history item pointing at them
  are cleaned up at launch. Re-copying text that was first stored without formatting now adds the
  formatting when the app you copy from supplies rich text itself.
- A single click in the popup selects a row immediately instead of waiting out the double-click
  delay.

### Security
- **Fewer private copies land in history.** With *Ignore items marked as concealed/sensitive* on
  (the default), copies marked as auto-generated and copies carrying the 1Password app's own marker
  are skipped along with concealed ones. **Fast append** (double ⌘C) now follows the same rules as
  ordinary capture: it ignores the apps on your ignore list, sensitive copies and copies made while
  *Keep plain text* is off, and only merges when the newest history item really is what you just
  copied.
- **Copied web content can no longer make Mukker load anything.** HTML on the clipboard is stripped
  of images, frames, scripts, stylesheets and every other remote reference before it is converted
  to rich text, and the conversion now only runs for a genuinely new item, with a time limit.
- **Your history folder is private to your user account.** The database, its images and rich-text
  files are readable by you only, and existing folders are tightened at launch.
- **Snippet imports are size-limited**: `.alfredsnippets` bundles over 10 MB uncompressed or with
  more than 5,000 entries, and Mukker snippet files over 20 MB, are refused before they are
  unpacked or read.

## [1.1.1] - 2026-10-06

### Fixed
- Network submenu: an adapter that has been unplugged (a dock, a USB Ethernet dongle) keeps its
  name instead of showing as `en6`.
- Network totals no longer count the Thunderbolt Bridge, whose traffic already crosses its
  member ports.
- The Homebrew cask uses `postflight_steps`, so installing or upgrading no longer prints a
  deprecation warning.

### Changed
- The README now shows the menu bar, the menu, the popup, the editor and every Settings tab.

## [1.1.0] - 2026-10-06

### Added
- **Bandwidth monitor.** The current download/upload rate sits in the menu bar to the left of the
  date, as an inverted fixed-width badge (`↓1,1 ↑0,3 Mbps`) refreshed every 5 s by default. A new
  *Network* submenu lists the data each interface transferred today — and optionally this week and
  this month — with the active interface checked. Configured in the new **Settings → Network** tab.

### Changed
- The menu bar date glyph is taller (20 pt) with condensed digits, so the day number reads larger.
  A new **Menu bar size** slider (Settings → Calendar or Network) scales the date and the network
  badge together, from 12 to 20 pt (19 pt by default).

## [1.0.0] - 2026-09-03

### Changed
- **Editor toolbar is now two rows.** Window chrome (undo/redo, zoom, image size, Copy and Save)
  sits on top; **Copy and Save** lead the row below, sitting directly under the traffic lights —
  the top row has to reserve that space for the window buttons, so nothing in it can reach the
  window's leading edge. Both are filled accent capsules carrying their labels, so the primary
  actions look like primary actions. The thirteen tools are grouped into related clusters instead
  of one undifferentiated run, and the color swatches and width slider are **contextual** — they
  appear only for a tool that actually draws something.
- Editor: the active tool is filled with the accent color instead of a 25%-opacity tint that was
  easy to miss at a glance, and every toolbar control answers the pointer with a hover highlight.
- Editor: **the pointer now matches the tool** — a crosshair to draw or crop, an open hand (closed
  while dragging) to pan, an I-beam for text. Previously every tool showed the plain arrow.
- Editor: switching tools with the keyboard names the tool in the on-screen HUD, so a keypress is
  confirmed even when you're looking at the canvas rather than the toolbar.
- Editor: arming the crop tool no longer shoves the toolbar sideways — Apply/Cancel take over the
  trailing slot of the second row, swapping one cluster for another.
- Editor: the **text background toggle** sits beside the text tool in the palette, next to the only
  tool it applies to, instead of at the far end of the style controls past the swatches and slider.
- Editor: **Esc puts the pointer tool back.** It already cancelled a pending crop and dropped a
  selection; with neither pending it now disarms the active tool rather than doing nothing (or, with
  *Esc copies to clipboard and closes editor* on, closing the window straight away). Copying and
  closing takes one more press from a drawing tool.
- Editor: **the editor window can now be narrower.** Its 1080 pt minimum width existed only to keep
  the one-row toolbar visible; it is now 1010 pt — what the widest toolbar state actually needs —
  so a small capture opens in a correspondingly smaller window. The window enforces that floor
  itself now, so it can no longer be dragged narrow enough to clip the toolbar.
- Editor: drawing is smoother — the base image is no longer re-wrapped and resampled on every
  frame of a drag, and freehand strokes drop points too close together to see instead of
  accumulating one per mouse event.
- Settings → Capture and the editor toolbar now render the same color-swatch component, so the
  two palettes can't drift apart again.

### Fixed
- Editor: ⌘Z while typing in a text annotation undid the entire editor state instead of the text
  edit. Undo/redo are now handled alongside the editor's other keys, which stand down while a text
  field has focus.

## [0.8.1] - 2026-09-02

### Added
- **Hourly chime.** A new section in **Settings → Calendar** plays a sound at the top of every
  hour, on whichever output device the Mac is currently using. Pick the sound from the built-in
  system sounds (with a Test button), and limit it to a range of hours — 9:00 to 22:00 out of the
  box, and a range that ends before it starts wraps past midnight. Off by default.

## [0.8.0] - 2026-09-02

### Added
- **Calendar in the menu bar.** The menu bar item now shows today's date — a calendar-page icon
  carrying the day number, which is all it shows out of the box. Clicking it drops down a month
  calendar you can page through, jump back to today from, and pick any day in; under it sits that
  day's schedule, read from the system calendars in each calendar's own colour, and days with
  something on them are marked with a dot in the grid. The rest of the menu is unchanged,
  underneath. A new **Settings → Calendar** tab picks what shows next to the day number
  (weekday, `Sep 2., Wed`, your own date pattern — with a live preview), which day the week starts
  on, whether to show week numbers, and which calendars count; a calendar you subscribe to later
  is included automatically.
- **Calendar access** is a new permission, listed alongside the others in
  **Settings → Permissions**. It is **read-only** — Mukker never creates, changes or stores an
  event — and entirely optional: without it the calendar still works, just without the events.

### Changed
- **The menu is no longer translucent.** macOS draws menus over a blurred view of whatever is
  behind them, which made the calendar grid hard to read; Mukker's menu and its submenus are now
  opaque.
- **Keep Awake shows itself differently** while the date is on. The date has taken over the icon,
  so instead of swapping glyphs the calendar page fills in solid — with the day number showing
  through it — while the Mac is being held awake. Turn the date off in Settings and the old icon
  swap comes back.

## [0.7.0] - 2026-09-02

### Added
- **Window tiling.** Four global shortcuts snap the frontmost window to half of the screen it is
  already on, filling the space between the menu bar and the Dock: **⌃⌘←** left half, **⌃⌘→**
  right half, **⌃⌘↓** top half, **⌃⌘↑** bottom half. The move is immediate — no animation and no
  focus change. A new **Settings → Windows** tab holds the on/off switch, the four rebindable
  shortcuts and an optional gap between tiled windows; switching tiling off releases the ⌃⌘arrow
  combos back to other apps rather than swallowing them. Moving windows uses the Accessibility
  permission Mukker already needs for pasting, so nothing new to grant on an existing install —
  **Settings → Permissions** now lists moving windows alongside pasting, double-⌘C merging and
  scrolling capture, and stays the one place any permission is granted.

## [0.6.0] - 2026-08-21

### Fixed
- **The popup no longer needs a second ⌘E press.** Three separate defects could each swallow a
  press: the popup was ordered behind another window (the capture editor, Settings, an alert) while
  still counting as open, so the next press "closed" something you couldn't see; `hidesOnDeactivate`
  tied the panel's visibility to app activation, which macOS 14 can refuse; and ⌘E arriving twice
  (global hotkey plus the menu item's key equivalent) could open then immediately close it. The
  hotkey now only closes the popup when it actually has focus, and re-shows it otherwise.

### Removed
- **Migration from pre-rename installs is gone**, along with every trace of the app's former
  identity. This is a **breaking change** if you are upgrading from a build older than 0.5.0:
  the old database, preferences and popup shortcut are no longer adopted on first launch, and
  snippet files exported by those builds no longer import. Export your snippets with 0.5.0 first if
  you still need them.

## [0.5.0] - 2026-08-19

### Added
- **Keep Awake** — a third feature set alongside clipboard/snippets and capture. A *Keep Awake*
  submenu in the menu bar stops the Mac idling to sleep, and the menu-bar icon changes while it's
  on so the state is visible at a glance.
  - An activation lasts **2 hours** by default and then releases itself; the menu shows the time
    remaining and offers one-off durations from 5 minutes to 5 hours, or until you turn it off.
  - **Settings → Keep Awake** sets the default duration, whether to turn on at launch, whether to
    let the display sleep while the machine keeps running, and whether an explicit manual sleep
    turns it off.
  - The underlying power assertion is short-lived and refreshed on a timer, so a crash can't leave
    your Mac pinned awake with nothing left to release it.

### Changed
- **The app's data identity is now Mukker**, matching its name. The bundle identifier is
  `com.mukker.Mukker`, storage moved to `~/Library/Application Support/Mukker/mukker.sqlite`, and
  new snippet exports are written as `mukker.snippets.v1`.
  - Your history, snippets and settings are **migrated automatically on first launch** — copied,
    not moved, so an older build still works if you roll back.
  - Snippet files exported by earlier builds still import (the previous format string stays in
    `MukkerExport.acceptedFormats`).
  - **You must re-grant Accessibility and Screen Recording once**: a bundle-identifier change
    makes macOS treat this as a new app, and permissions are the one thing no migration can carry.
  - The export/import types were renamed to match the format; the Homebrew cask is now `mukker`.

### Removed
- **Dead pixelate codepath** — `ImageEffects.pixellate`, `EditorViewModel.pixelatedBase`/
  `pixelatedLayer`/`displayPixelatedLayer` and `AnnotationCanvas.pixelatedImage`. The canvas
  stored the pre-rendered pixelated image and never drew it; blur has been rendered by
  `AnnotationLayer.drawBlur`'s graphics filter all along.
- `ImageExporter.savePanel`, `PopupResult.isSnippetSection`, `ClipboardCache.clearUnpinned` and
  `KeyCombo.displayString` — no callers.

### Fixed
- **Renaming no longer breaks the tests.** The Swift module is pinned to `AppCore`
  (`PRODUCT_MODULE_NAME`), so `@testable import` survives a rename; previously a rename left the
  test target unable to resolve the app module, which `make build` doesn't catch.
- **`scripts/rename.sh` no longer rewrites frozen identity in the docs.** It used to
  find-and-replace the old name everywhere, turning accurate statements about the Application
  Support folder, the bundle ID and the export format into false ones.
- `Branding.snippetExportFormat` is now actually the source of the export format string rather
  than an unused duplicate of it.

## [0.4.0] - 2026-08-19

### Added
- **Screen capture and annotation** — the whole capture app is now part of Mukker:
  area, fullscreen and scrolling capture, and the borderless annotation editor
  (arrow, line, rectangle, rounded rectangle, ellipse, text, highlight,
  blur/pixelate, freehand pen, numbered counter), with crop, movable base image,
  wheel zoom, and copy/save as PNG or JPEG.
- **Menu bar submenus** — one icon, with *Clipboard & Snippets* and *Capture*
  submenus so each feature set keeps its own entry points.
- **First-run migration** — an existing pre-merge database (with its image and
  rich-text sidecars) is adopted automatically, and the capture app's preferences
  are imported from its old defaults domain, so nothing is lost in the merge.

### Changed
- **Settings is one window with five tabs** — *Clipboard* and *Capture* carry each
  original app's settings, while *Hotkeys*, *Permissions* and *About* are shared.
- **One permission service** — Accessibility and Screen Recording are now handled
  by a single implementation with a single status view. One Accessibility grant
  covers pasting, double-⌘C merging and scrolling capture.
- **One hotkey manager** — the popup shortcut and the three capture shortcuts are
  registered together from a shared `ShortcutSettings`, and all four are editable
  in the Hotkeys tab. An existing popup shortcut is migrated across automatically.
- **Renaming the app is a one-command operation** — source directories are named
  `App/`/`AppTests/`, product-name strings funnel through `Branding.swift`, and
  `scripts/rename.sh` handles the rest. Data locations deliberately don't follow
  a rename.

---

Everything below is the history of the two apps before they merged.

## Clipboard & snippets (pre-merge)

## [0.3.2] - 2026-06-15

### Changed
- **Popup size is now relative to the screen** — instead of a fixed
  100%–300% scale of an 820×480 base, the popup is sized as a percentage of the
  available screen (`visibleFrame`), 30%–90% (default 60%). It preserves the
  popup's proportions and fits them into that percentage, so it scales sensibly
  across laptops and external displays. The Settings → General slider now reads
  in percent-of-screen, and the results-list/preview split is computed
  proportionally via a `GeometryReader`.
- **Popup is centered both horizontally and vertically** — removed the previous
  ~15% upward vertical offset so it now opens at the true center of the screen.

## [0.3.1] - 2026-06-10

### Fixed
- **Custom popup background now reads correctly in dark mode** — the popup's
  appearance is forced to match the chosen background's luminance, so a light
  background gets dark text (and a dark background light text) regardless of the
  system light/dark setting.

## [0.3.0] - 2026-06-10

### Added
- **Customizable popup appearance** (Settings → General → Appearance) — a new
  section lets you tailor the popup's look:
  - **Custom background color** — toggle + ColorPicker replaces the
    appearance-adaptive `PopupTheme` colors for the entire popup (search row,
    list, and preview panes) via the new `PopupPalette` helper. Ships enabled
    with a white (#FFFFFF) background.
  - **Colored bezel** — toggle + ColorPicker + width slider (0–12 pt) draws a
    `RoundedRectangle strokeBorder` around the popup edge. Ships enabled with a
    7 pt orange (#E69718) bezel.
  - Colors persist in `UserDefaults` as `#RRGGBBAA` hex (sRGB) via a new
    `Color+Hex.swift` extension. Changes take effect the next time the popup
    opens.

## [0.2.0] - 2026-06-10

### Added
- **Dark mode** — the popup follows the system appearance (light mode unchanged).
- The global shortcut now **toggles** the popup: press it again to close.
- **Clear History…** button (Settings → Clipboard → History) removes all unpinned
  items after confirmation; archives text to forever-history when enabled.
- ⌘V / ⌘A / ⌘X now work in the popup's search field; ⌘C copies the field's
  text selection when one exists.
- Hotkey recorder: Esc cancels recording, and a **Reset to Default** button
  restores ⌘E. The menu bar item shows the configured shortcut.
- Re-copying content already in history bumps it to the top instead of being
  ignored (honors the move-to-top setting).

### Changed
- The snippet editor **autosaves** pending edits when you switch snippets.
- Deleting a collection or snippet in the Snippets Manager asks for
  confirmation (collection deletes cascade to their snippets).
- Preview timestamps use your locale's time format.
- Faster popup rendering: image rows use cached thumbnails instead of decoding
  full PNGs on every keystroke.

### Fixed
- Fast-append no longer pastes stale rich text: merging clears the item's
  outdated RTF, so formatting-aware apps receive the merged text.
- On-disk image/RTF files are deleted on **every** deletion path (max-items
  trim, item delete, clear, retention), fixing a steady disk leak.
- The max-items trim follows the last-used order, so a recently reused item
  can no longer be silently removed.
- Image clips record true pixel dimensions (retina screenshots no longer
  report half their size).

## [0.1.5] - 2026-06-09

### Added
- **Configurable popup size** — a new Settings → General tab exposes a slider
  (100 %–200 %) that scales the popup window. The default is now **130 %**
  (1066 × 624), up from the previous 820 × 480. The list column scales
  proportionally; row heights and fonts stay the same so more content is
  visible. Changes take effect the next time the popup opens.

## [0.1.4] - 2026-06-09

### Added
- Settings: **About** tab — shows the app icon, name, version and build number, a
  link to the GitHub repository, and the changelog (read from the bundled
  `CHANGELOG.md`).
- **Start at Login** option.
- Option to show the clipboard preview in plain text.

## [0.1.3] - 2026-06-03

### Changed
- The popup now always resets its selection to the first row and scrolls to the
  top each time it opens.

## [0.1.2] - 2026-05-29

### Added
- Skip clipboard items marked concealed/sensitive by password managers, and skip
  copies originating from password-manager browser extensions.

### Fixed
- Refresh the snippet cache after an import so changes show immediately.

## [0.1.1] - 2026-05-29

### Added
- Initial release: a menu-bar utility combining **clipboard history** and
  **snippets**, opened with a global shortcut (⌘E by default) into a centered
  floating popup that pastes the selected item into the previously-active app.
- Rich-text support in history, with plain-text paste via ⌘⇧V.
- "Forever history" archive for deleted text items.
- Read-only import of `.alfredsnippets` bundles.
- ⌘C in the popup copies the selected item without pasting.
- Fast-append (double-tap ⌘C) merges the just-copied text onto the previous item.
- Per-kind retention and ignore-list settings.

## Capture & annotation (pre-merge)

## [0.1.8] - 2026-06-10

### Changed
- Editor: **toolbar press feedback** — every toolbar button now shows a springy scale-down
  animation and a soft gray highlight flash when pressed. Copy and Save use a stronger
  `prominent` variant with a deeper press (78 % scale) and an accent-colored highlight, so
  the click registers visually even when the window closes immediately after.

## [0.1.7] - 2026-06-10

### Added
- Settings / Editor: **"Esc copies to clipboard and closes editor"** — a new opt-in General
  setting (off by default). When on, pressing `Esc` with no pending crop and nothing selected
  copies the capture and closes the window (regardless of "Close editor after copying").
  Cancelling a crop and deselecting an annotation still take priority.

## [0.1.6] - 2026-06-10

### Fixed
- Editor: **window memory leak** — editor windows now deregister from `AppDelegate` on close so
  they are properly released; the double-capture re-entry guard (which was checking a stale
  reference) is also fixed.
- Editor: **selection style stomping** — selecting an existing annotation loads its style into
  the toolbar instead of overwriting it with the current defaults; toolbar style edits now mutate
  only the changed field (color, thickness, or text size) and leave other properties intact; undo
  records one entry per slider drag (on commit) rather than per tick.
- Editor: **stale text bounds** — text annotation rects now resize to the rendered text on every
  draw so hit-testing and export no longer clip or miss text.
- Editor: **keyboard gaps** — `⌘C` copies the capture to the clipboard from anywhere in the
  editor; `⌘W` closes the editor window; `Esc` now also ends inline text editing (in addition to
  deselecting and cancelling crop); `Return` applies a pending crop.

### Added
- Editor: **VoiceOver / accessibility** — toolbar buttons, color swatches, and sliders all carry
  descriptive accessibility labels so the editor is fully navigable with VoiceOver.

### Changed
- Editor: zoom steps are now multiplicative (smoother feel at all zoom levels).
- Capture: cursor is restored correctly while a scrolling capture is in progress.
- Settings: the monolithic `SettingsView` has been split into per-tab source files —
  `GeneralSettingsView`, `HotkeysSettingsView`, `ToolsSettingsView`, `PermissionsSettingsView`,
  and `AboutSettingsView` — for easier maintenance.

## [0.1.5] - 2026-06-09

### Fixed
- Editor: a freshly captured image now opens **centered with an equal transparent
  margin on all four sides**. The window reserves room for the configurable canvas
  padding, and the canvas scales from its center so the capture is no longer biased
  toward the top-left. Full-screen and scrolling captures still zoom to fit.

## [0.1.4] - 2026-06-09

### Added
- Settings: **About** tab — shows the app icon, name, version and build number, a
  link to the GitHub repository, and the changelog (read from the bundled
  `CHANGELOG.md`).
- Settings: **Permissions** tab — shows the live status (Granted / Not granted) of the
  Screen Recording and Accessibility permissions, with **Open System Settings** and
  **Request Access** buttons for each. Status refreshes automatically while the tab is open.

## [0.1.3] - 2026-06-02

### Added
- Settings (General): **Canvas padding** — a configurable transparent margin
  (default 24 pt) shown around the capture when the editor opens, so it presents as
  a small canvas floating in the checkerboard surround. On-screen only; the exported
  image is unchanged.

## [0.1.2] - 2026-06-02

### Added
- Settings (General): **Close editor after copying** and **Close editor after saving**
  — separate toggles, both on by default. When on, the editor window closes
  automatically once the capture is copied to the clipboard or successfully saved.
  Saving that fails leaves the window open so the error is visible.
- Editor toolbar shows a **`N pt` readout** next to the line-width / text-size slider.

### Changed
- Default **line width is now 2 pt** (was 5).
- **Highlight** is drawn with **rounded corners**.
- Tool keys swapped: **R = rounded rectangle, O = rectangle**.
- The capture **dimming overlay no longer fades** in/out (instant show/hide).

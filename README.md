# Mukker

A native macOS menu-bar utility that combines a **calendar**, **clipboard history**, **text
snippets**, **screen capture with annotation**, **window tiling**, a **bandwidth monitor**, a **Razer mouse battery** readout,
**translation of what you select or copy**, **on-device dictation** and **keeping your Mac awake** in one app. The menu bar shows today's date and drops down a month calendar with the day's
events; a quick popup on a global shortcut pastes back into the app you were just using; a
capture shortcut opens a screenshot in a full annotation editor; a ⌃⌘arrow snaps the frontmost
window to half the screen.

<p align="center">
  <img src="docs/screenshots/menubar.png" alt="The menu bar item: the network speed badge next to the date" height="44">
</p>

<p align="center">
  <img src="docs/screenshots/menu.png" alt="The menu: a month calendar, with the Network submenu listing data transferred per interface" width="640">
</p>

## Features

### Calendar

- **Today's date in the menu bar** — the icon is a calendar page carrying the day number, so the
  date is readable at a glance without opening anything.
- **Optionally more beside it** — weekday, month and day, `Sep 2., Wed`, or your own
  `DateFormatter` pattern. Configured in **Settings → Calendar**, with a live preview.
- **A month calendar in the menu** — page back and forward, jump back to today, and pick any day.
  Days that have something scheduled are marked with a dot.
- **The selected day's events** are listed underneath, in their calendar's colour, straight from
  the system calendars. Read-only: Mukker never creates, changes or stores an event.
- **Choose which calendars count** in **Settings → Calendar**; one you subscribe to later is
  included automatically. Needs Calendar access, granted in **Settings → Permissions** — without
  it the calendar still works, just without events.
- **An hourly chime** — a sound at the top of every hour, on whichever output device the Mac is
  currently using. Pick the sound and the hours it runs between in **Settings → Calendar**; a
  range that ends before it starts wraps past midnight. Off by default.

### Clipboard & snippets

<p align="center">
  <img src="docs/screenshots/popup.png" alt="The clipboard popup: snippet collections above the clipboard history" width="720">
</p>

- **Clipboard history** — text (incl. **rich text**/formatting), images, and file lists, with per-kind retention and a max-items cap.
- **Snippets** — organize reusable text into collections; import `.alfredsnippets` snippet bundles and export/import Mukker's own JSON. Names are capped at 100 characters, and oversized imports are refused before they are unpacked (bundles over 10 MB uncompressed or 5,000 entries, Mukker files over 20 MB).
- **Fast popup** (⌘E) — a single searchable list of snippets + history; reads from an in-memory cache so it opens instantly. Press the shortcut again to close. Browse history in pages of 50. Search covers all retained clips, including text beyond the preview.
- **Fast append** — double-tap ⌘C to merge the new copy onto the previous text item. It follows the same privacy rules as ordinary capture.
- **Star a clip into snippets** right from the preview — pick a collection (or create one) and name the snippet; the name is prefilled with the clip's first line.
- **Forever history** *(optional, off by default)* — archives expired and trimmed text items as `.txt` files. When clearing manually, choose whether to archive first. Previously archived files stay in the folder.
- **Privacy** — ignores configured apps (password managers preloaded) and respects a max clip size. With *Ignore items marked as concealed/sensitive* on (the default) it also skips copies that apps mark as concealed, transient or auto-generated, copies carrying the 1Password app's marker, and copies from the password-manager browser extensions listed in Settings. Copied HTML is stripped of images, scripts and other remote references before it is turned into rich text, so a copy never makes Mukker load anything. **Clear History…** removes unpinned items from the database.
- **Screen-relative popup size** (30%–90% of your display) and a **customizable popup appearance** — background color plus a colored bezel with adjustable width.

### Capture & annotation

<p align="center">
  <img src="docs/screenshots/editor.png" alt="The annotation editor with shapes, an arrow, a highlight, a blur and a counter" width="720">
</p>

- **Area** (⌃⇧⌘4), **fullscreen** (⌃⇧⌘3) and **scrolling** (⌃⇧⌘5) capture.
- **Scrolling capture** shows progress. Press Esc to finish early. The selected height and a 256 MiB limit on the output bitmap determine how many rows fit.
- **Annotation editor** — arrow, line, rectangle, rounded rectangle, ellipse, text, highlight, blur/pixelate, freehand pen, and numbered counters, with configurable colors, line width and per-tool keys.
- **Crop, movable base image, wheel zoom**, and a checkerboard surround that exports white.
- **Copy or save** as PNG/JPEG, with optional 1× downscaling, a configurable destination folder, and auto-close after copy/save.

### Window tiling

- **Snap the frontmost window to half the screen** with a global shortcut — no clicking, no
  dragging, no animation.
- **Four actions, four shortcuts:** ⌃⌘← left half, ⌃⌘→ right half, ⌃⌘↓ top half, ⌃⌘↑ bottom half.
  All four are rebindable in **Settings → Windows**.
- **Halves fill the space between the menu bar and the Dock**, on whichever display the window is
  already on. An optional **gap** insets tiled windows if you prefer them not to touch.
- **Needs Accessibility access** — the same permission Mukker already uses to paste. Switch tiling
  off in Settings and the ⌃⌘arrow shortcuts are released back to other apps.

### Bandwidth monitor

- **The current network speed in the menu bar**, left of the date — `↓1,1 ↑0,3 Mbps`, the unit
  scaling between Kbps, Mbps and Gbps. A fixed-width badge, so the menu bar doesn't jump around.
- **Refreshes every 5 seconds** by default (1–30 s in **Settings → Network**).
- **Data transferred per interface** — Wi-Fi, Ethernet, Thunderbolt… — in the menu's *Network*
  submenu, with the active interface checked. Today by default; this week and this month can be
  switched on. VPN tunnels aren't counted twice, and only traffic while Mukker runs is recorded.

### Razer mouse battery

- **The battery level of a wireless Razer Viper** (Ultimate, V2 Pro, V3 Pro, Mini SE) in the
  menu's *Mouse* submenu — a coloured dot and a percentage (green, orange below 50%, red below
  the warning level), plus whether it is charging. Shown while the mouse or its receiver is
  plugged in.
- **A warning at the top of the menu** when the battery drops below 15% (5–40%, set in
  **Settings → Mouse**) and it isn't charging.
- Read straight over USB every five minutes and whenever the menu opens — no Razer software and
  no permissions needed. Switch it off in **Settings → Mouse**.

### Translate

- **Translate what you selected or just copied** — ⌘⇧E into English, ⌘⌥E into Hungarian, ⌃⌘E into German. The
  text selected in the frontmost app is translated; with nothing selected, the newest text in the
  clipboard history is (the source language is detected either way). The result is shown in a
  small floating panel next to the original, marked *from Selection* or *from Clipboard*, and
  copied so you can paste it straight away. Buttons in the panel redo it in another language.
- **Or let it pick the language** — ⌥⇧⌘E translates into a *default target* chosen by the text's
  own language, detected on your Mac: English and German go to Hungarian, Hungarian goes to
  German. Change each pairing in **Settings → Translate → Default target**.
- **A translated selection is copied too**, so the original sits in your clipboard history next
  to its translation (switch it off in **Settings → Translate**). It is read through the
  Accessibility permission, never with a simulated ⌘C. Native Mac apps (TextEdit,
  Notes, Mail, …) expose their selection, and Safari pages usually do. Chromium-based browsers
  (Chrome, Brave, Edge, …) and Electron apps (VS Code, Slack, …) work too, though the first press
  in one can take a second or two while it gets ready. If permission is missing, the app is
  excluded, or the selection cannot be read reliably, you choose whether to use clipboard history.
- **The panel is yours to arrange.** Drag it by its header and resize it by its edges (or set
  the size in **Settings → Translate**); it reopens where you left it, with an optional colored
  border like the clipboard popup's. The original text is editable — type or paste more and press
  ⌘↩ to translate again. Esc closes the panel, but not while it holds text you've typed and not
  yet translated; Close or ⌘W discard it.
- **Uses the subscription you already have, no API key.** Mukker hands the text to a command-line
  tool signed in with your own account: the **Codex CLI** for ChatGPT (`brew install codex`, then
  `codex login`) or the **Claude Code CLI** for Claude. Pick the engine, and optionally a model or
  the tool's path, in **Settings → Translate**.
- **Before the first translation with each provider**, Mukker asks you to confirm sending text to
  OpenAI or Anthropic through that tool. Requests count against your plan.
- Switching translation off releases the translation shortcuts for other apps.

### Dictation

- **Hold right ⌥, speak, let go** — what you said is typed into the app in front of you. A quick tap
  instead keeps listening until the next tap, so longer passages don't need a held key. Prefer
  plain push-to-talk or tap-to-toggle, fn instead of right ⌥, or any shortcut? It's all in
  **Settings → Dictation**. Esc cancels a recording; the key combined with another key (right ⌥+arrow,
  right ⌥+letter) is left alone.
- **Runs entirely on your Mac.** Speech is transcribed locally with
  [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) on the GPU — no account,
  no cloud, and the audio never touches the disk. The default model is **Whisper Large v3
  Turbo**; **Parakeet Ultra** (most accurate, detects the language itself) and the lighter
  **Whisper Small** are one click away. Models are downloaded once from Hugging Face, pinned to
  an exact version and checked against a checksum.
- **English, German and Hungarian.** Pick one, or leave it on Automatic and tick the languages you
  speak — each recording is matched to one of those.
- **Pick the microphone** (with a live level test), the start/stop sounds and the small
  *Listening… / Transcribing…* pill at the bottom of the screen; the menu bar icon turns red while
  recording.
- Dictation and the clipboard popup check the destination again before pasting. If focus
  changes, Mukker leaves the text on the clipboard for you to paste manually. A newer copy
  cancels the pending paste.
- macOS also acts on the 🌐 key by itself: set **System Settings → Keyboard → Press 🌐 key to →
  Do Nothing** (the Dictation tab has a button for it). fn only exists on Apple keyboards.

### Keep awake

- **Stop the Mac idling to sleep** while a long job runs — one click in the menu bar, no Terminal.
- **Timed by default** — an activation lasts **2 hours** and then releases itself, so you can't
  leave the Mac pinned awake by accident. Pick a different length from the *Keep Awake* menu
  (5 minutes through 5 hours, or until you turn it off), or change the default in
  **Settings → Keep Awake**.
- **The menu shows the state** and the time remaining; with the date switched off, the menu-bar
  icon also fills in solid while Keep Awake is on.
- **Optionally let the display sleep** while the machine keeps running, turn it on automatically at
  launch, and have it stand down when you close the lid or sleep the Mac yourself.

Captures copied to the clipboard also land in your clipboard history, so a screenshot you took
five minutes ago is still one ⌘E away.

## Settings

Every feature set has its own tab; Hotkeys, Permissions and About are shared.

| | |
| --- | --- |
| <img src="docs/screenshots/settings-clipboard.png" alt="Clipboard settings" width="400"><br>**Clipboard** — popup size and look, history retention | <img src="docs/screenshots/settings-capture.png" alt="Capture settings" width="400"><br>**Capture** — output folder and format, editor behaviour |
| <img src="docs/screenshots/settings-network.png" alt="Network settings" width="400"><br>**Network** — menu bar speed, refresh interval, periods | <img src="docs/screenshots/settings-calendar.png" alt="Calendar settings" width="400"><br>**Calendar** — menu bar date and size, week start, events |
| <img src="docs/screenshots/settings-keepawake.png" alt="Keep Awake settings" width="400"><br>**Keep Awake** — default duration, sleep behaviour | <img src="docs/screenshots/settings-windows.png" alt="Window tiling settings" width="400"><br>**Windows** — tiling shortcuts and gap |
| <img src="docs/screenshots/settings-hotkeys.png" alt="Hotkey settings" width="400"><br>**Hotkeys** — popup and capture shortcuts | |

## Shortcuts

| Key | Action |
| --- | --- |
| ⌘E | Open / close the popup |
| ⌃⇧⌘4 / ⌃⇧⌘3 / ⌃⇧⌘5 | Capture area / screen / scrolling |
| ⌃⌘← / ⌃⌘→ | Tile the frontmost window to the left / right half |
| ⌃⌘↓ / ⌃⌘↑ | Tile the frontmost window to the top / bottom half |
| ⌘⇧E / ⌘⌥E / ⌃⌘E | Translate the selection (or the latest clipboard text) into English / Hungarian / German |
| ⌥⇧⌘E | Translate the selection (or the latest clipboard text) into the default target for its language |
| Right ⌥ (hold, or tap) | Dictate into the frontmost app |
| ↑ / ↓ | Move selection in the popup |
| Return | Paste selected item (with formatting) |
| ⌘⇧V | Paste **without** formatting (plain text) |
| ⌘C | Copy selected item to the clipboard (no paste) |
| → / Return on a collection | Drill in |
| ⌘, | Open Settings |
| Esc | Close |

The popup and capture shortcuts are configurable in **Settings → Hotkeys**; the four tiling
shortcuts live in **Settings → Windows** and the four translate shortcuts in
**Settings → Translate**, and the dictation key in **Settings → Dictation**, each next to the
switch that turns them on and off. A new
shortcut has to include ⌘, ⌃ or ⌥ (F1–F20 may be used on their own), since a global shortcut
takes its key away from every other app; one recorded before 1.3.0 without a modifier keeps
working until you record a new one. The calendar has no shortcut — it is the menu bar item itself.

## Where your data lives

Clipboard history and snippets are stored in a SQLite database at
`~/Library/Application Support/Mukker/mukker.sqlite`, with image and rich-text sidecar files
alongside it. The folder is readable by your user account only (folders `0700`, files `0600`;
Mukker tightens an existing folder at launch). Saved screenshots go wherever you point
**Settings → Capture → Screenshots folder**, defaulting to the Desktop, and never overwrite an
existing file. Files are named by date and time without spaces — `scr_2026-11-24_09-41-12.png` —
and a second save in the same second is numbered (`…_2.png`). Dictation models live
in `~/Library/Application Support/Mukker/models/` (delete them from **Settings → Dictation**);
audio stays in memory. Transcripts go to the clipboard and can be saved by clipboard history and Forever History.

Upgrading from a build older than 0.5.0, which stored its data under a different name? **Nothing is
carried over automatically** — 0.6.0 removed the one-shot migration. The old folder is left
untouched, so you can move the data across by hand: **quit Mukker first** (copying a live SQLite
database risks a corrupt copy), then copy the old database — along with its `-wal`/`-shm` siblings
and the `images/`/`richtext/` sidecar folders — into `~/Library/Application Support/Mukker/`,
renaming the database and its siblings to `mukker.sqlite`. Settings, the popup shortcut and
snippet files exported by those builds are not read any more.
That upgrade path also changed the bundle identifier, so macOS treats this as a new app:
**Accessibility and Screen Recording have to be granted once more** (Settings → Permissions has
buttons for both).

## Permissions

One **Accessibility** grant covers everything that needs it: pasting into the active app,
double-⌘C merging, auto-scrolling during scrolling capture, window tiling, reading the selected
text to translate (without it, translation uses the newest clipboard text), and noticing the
dictation key. **Screen Recording** is additionally required for capture, and **Microphone** for
dictation. All are shown live, with grant buttons, in
**Settings → Permissions**.

## Build / run

The Xcode project is generated from `project.yml` by [XcodeGen](https://github.com/yonaskolb/XcodeGen).
A `Makefile` wraps the common flows:

```bash
make build    # regenerate project + build
make run      # build and launch
make test     # run the test suite
```

SPM dependencies (resolved on first build): GRDB.swift, HotKey, ZIPFoundation.

## Windows version

`windows/` holds a native Windows 10/11 port (.NET 8, WPF): clipboard history + snippets, capture
with annotation, and translate, living in the notification area. It shares the snippet export
format and the history database schema with this app. See [`windows/README.md`](windows/README.md).

## Renaming the app

The product name is not baked into the tree: source directories are `App/` and `AppTests/`,
the `Makefile` reads the scheme out of `project.yml`, and every user-facing name comes from
`App/Support/Branding.swift`.

```bash
make rename NAME=NewName                                 # product name only
./scripts/rename.sh NewName --bundle-id com.me.NewName   # also change the bundle ID
./scripts/rename.sh NewName --repo https://github.com/me/newname
```

It rewrites `project.yml`, `Info.plist`, the docs and (with `--repo`) `Branding.repoURL`, then
regenerates the Xcode project. Nothing moves on disk.

Data locations deliberately do **not** follow a rename — the Application Support folder name, the
database file name, the bundle identifier and the snippet export format string are frozen in
`Branding.swift` so existing databases, permission grants and previously exported files keep
working. The script derives its protect-list from those constants and skips doc lines mentioning
them, so it can't quietly rewrite them. Moving the data identity too is a deliberate, separate
change: update the constant *and* add a migration step that adopts the old value. There is none in
the tree today, so on its own each one costs something different — renaming the folder or the
database file starts the app from an empty history, changing the bundle identifier drops your
settings and permission grants, and changing the export format string makes previously exported
snippet files unreadable.

## Install

Mukker is signed with a Developer ID and notarized by Apple (from 1.6.2).

- **DMG** — download from [Releases](https://github.com/miklos-szel/mukker/releases), open it, and drag the app to `/Applications`. Gatekeeper opens it normally. After updating from a version before 1.6.2, macOS treats the app as new, so re-grant Accessibility, Screen Recording, Microphone and Calendar access once.
- **Homebrew** — this repo is its own tap, so point Homebrew at it once and install from it:

  ```bash
  brew tap miklos-szel/mukker https://github.com/miklos-szel/mukker
  brew install --cask miklos-szel/mukker/mukker
  ```

  Upgrades come with `brew update && brew upgrade --cask mukker`.

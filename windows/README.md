# Mukker for Windows

A notification-area utility for Windows 10/11 combining four of the macOS Mukker app's feature
sets (the Mac calendar is left out — the taskbar clock already has one):

- **clipboard history + snippets**
- **screen capture with annotation**
- **translation** of the selected text or of what you just copied
- **dictation**: speak and the text is typed into the app in front, transcribed on your PC (x64 build)

Builds for Windows on ARM (arm64) and x64.

## Features

### Tray icon

- **Left click** for the actions: translate to English, Hungarian or German, the clipboard popup, the
  three captures — each with its shortcut beside it — and Start/Stop Dictation.
- **Right click** for the **Snippets Manager**, **Clear History**, **Settings** and **Quit**.
- **Hourly chime** (off by default, **Settings → About**):
  - any sound from `C:\Windows\Media`
  - only between the hours you choose
  - a range that ends before it starts runs past midnight

### Clipboard & snippets

- **History of text** (including rich text: RTF, and HTML sanitised of anything that could load
  remote content), **images** and **file lists**, with a retention period per kind and a maximum
  item count. Pinned items are never removed.
- **Fast popup** (**Ctrl+Shift+Space**):
  - **Search:** one searchable list with snippet collections above the clipboard history.
  - **Paste:** Enter pastes into the app you were using.
  - **Plain text:** Ctrl+Shift+V pastes without formatting.
  - **Copy only:** Ctrl+C copies without pasting.
  - **Pin:** Ctrl+P pins an item.
  - **Collections:** → or Enter opens a collection, and ← or Backspace goes back.
  - **Close:** Esc or the shortcut again.
- **Snippets** in collections, edited in the Snippets Manager. You can also save a clip as a
  snippet with the star in the preview, or right-click a clip → Add to Collection. Import and
  export use Mukker's JSON format (`mukker.snippets.v1`), which is shared with the macOS app.
- **Fast append** (optional) — press Ctrl+C twice quickly to append the new copy to the previous
  text item.
- **Privacy:**
  - Ignores copies from listed apps (password managers preloaded).
  - Ignores copies that apps mark as excluded from clipboard history.
  - Ignores copies from password-manager browser extensions.
- **Forever history** (optional) archives expired and trimmed text as `.txt` files. When clearing
  manually, choose whether to archive first. Existing archive files and pinned items stay.
- Popup size as a share of the screen, plus a custom background and bezel colour.

### Capture & annotation

- **Area** (Ctrl+Shift+4):
  - selects on a frozen screenshot, across monitors and DPI scales
  - shows a live size badge
  - offers an optional magnifier with a colour readout
- **Fullscreen** (Ctrl+Shift+3) captures the monitor under the mouse.
- **Scrolling capture** (Ctrl+Shift+5) — select an area; Mukker scrolls it and stitches the frames.
  Press Esc to finish early. The output bitmap is limited to 256 MiB.
- **Editor tools:**
  - **Shapes:** arrow, line, rectangle, rounded rectangle, ellipse.
  - **Freehand:** pen.
  - **Text:** inline.
  - **Counter:** numbered circles.
  - **Highlight.**
  - **Blur:** pixelates whatever is beneath it, annotations included.
  - **Crop.**
  - **Tool keys:** V, M, A, L, O, R, E, P, T, N, H, B, C. A held Shift constrains lines to 45° and
    shapes to squares and circles.
- **Editing:**
  - The select tool moves and reshapes annotations and also moves the image itself.
  - Double-click a text annotation to edit it.
  - Undo and redo keep 50 steps.
  - Mouse-wheel zoom, Ctrl+0 to fit, Ctrl+1 for actual pixels.
- **Output:** **copy** (Enter / Ctrl+C) or **save** (Ctrl+S) as PNG or JPEG. Saving goes silently
  to the folder of your choice and never overwrites a file. Optionally downscales to 100% scale.
- Copied captures land in the clipboard history.

### Translate

- **Ctrl+Shift+E** → English, **Ctrl+Shift+H** → Hungarian, **Ctrl+Shift+G** → German.
- **Ctrl+Shift+T** → the *default target* for the text's own language, detected on the PC:
  Hungarian from English and German, German from Hungarian. Change each pairing in
  **Settings → Translate → Default target**.
- **The source:** the text selected in the focused app, read through UI Automation (never a
  simulated Ctrl+C) and then copied, so it lands in the clipboard history beside its translation
  (switch that off in **Settings → Translate**). With no selection, it uses the newest text in history.
  If the app is ignored or the selection cannot be read reliably, Mukker asks first. Chromium-based browsers (Chrome, Edge, Brave…) and Electron apps
  (VS Code, Slack…) build their accessibility data only when asked, so the first press in such an
  app shows "Reading the selection…" for a second or two.
- **The translation service:** the **Codex CLI** (ChatGPT, the default) or the **Claude Code CLI**,
  signed in with your own subscription. Mukker asks before sending your first translation to
  each provider. Mukker stores no API key.
- **The result** shows in a floating panel and is copied to the clipboard. Its buttons:
  - **Copy**
  - **Translate to English / Hungarian / German** (Ctrl+Enter repeats the current language)
  - **Close**
- **Editable source:** type or paste into the original text and press Ctrl+Enter (or a Translate
  button) to translate it. While it holds text you haven't translated yet, Esc no longer closes the
  panel (Close or Ctrl+W do) and the translate shortcuts translate that text.
- **Move and resize:** drag the panel by its title and resize it by its edges; it reopens where
  and as you left it. Width, height and an optional coloured border (on by default, like the
  popup's bezel) are in **Settings → Translate → Panel**.
- Esc closes the panel, and so does the same shortcut again.
- **Setup:** install the CLI first and sign in once:
  - Codex: `npm install -g @openai/codex`, then `codex login`
  - Claude Code: `irm https://claude.ai/install.ps1 | iex` in PowerShell, then `claude` → `/login`

### Dictation

- **Hold Ctrl+Win, speak, let go**: the speech is transcribed **on your PC** and typed into the
  app in front. The text stays on the clipboard and can be recorded in history. If the
  target changes, Mukker skips the automatic paste and tells you.
- **Activation:** held for at least 0.3 s it is push-to-talk; a short tap keeps listening until the
  next press. Push-to-talk only and tap-to-toggle only are options, and a custom shortcut can
  replace Ctrl+Win.
- Ctrl+Win combined with another key (Ctrl+Win+→, Ctrl+Win+D) is left to Windows and cancels the
  recording; Esc cancels too. Releasing Ctrl+Win never opens the Start menu.
- **Language shortcuts** (optional, not set by default): one shortcut each for English, German and
  Hungarian that dictates in that language whatever the Language setting says. Whisper models only.
- **Models**, downloaded once from Hugging Face and checked against a fixed checksum: **Whisper
  Large v3 Turbo** (default), **Parakeet Ultra** and **Whisper Small**. Languages: English, German
  and Hungarian — fixed, or *Automatic* among the ones you tick.
- **Feedback:** soft start/stop/paste sounds (volume adjustable), a *Listening / Transcribing* pill
  at the bottom of the screen, and a red dot on the tray icon while recording.
- **Privacy:** audio never leaves the PC and is never written to disk; the log has lengths and
  timings, never the text. If Windows blocks microphone access, **Settings → Dictation** says so
  and opens the privacy page.
- **x64 only:** the speech engine (transcribe.cpp) has no Windows-on-ARM build, so Dictation is in
  the x64 `Mukker.exe`. That build also runs on Windows on ARM, under emulation (slower).

All shortcuts can be changed in **Settings → Hotkeys** and **Settings → Translate**. The defaults
avoid Ctrl+Alt, which is AltGr on many European keyboard layouts.

## Data

| What | Where |
| --- | --- |
| History database | `%LOCALAPPDATA%\Mukker\mukker.sqlite` (same schema as the macOS app) |
| Images / rich text | `%LOCALAPPDATA%\Mukker\images`, `…\richtext` |
| Dictation models | `%LOCALAPPDATA%\Mukker\models` |
| Settings | `%APPDATA%\Mukker\settings.json` |
| Log (never contains clipboard text) | `%LOCALAPPDATA%\Mukker\mukker.log` |

## Building

Requires the .NET 8 SDK. The app builds on macOS or Linux too (`EnableWindowsTargeting`).

```bash
dotnet build                      # everything
dotnet test tests/Mukker.Core.Tests
scripts/publish.sh                # dist/win-arm64/Mukker.exe and dist/win-x64/Mukker.exe
```

`publish.sh` first runs `scripts/fetch-native.sh`, which downloads the pinned transcribe.cpp
0.4.2 x64 build (checked against its SHA-256) into the git-ignored `native/win-x64/`; the win-x64
exe carries it inside and unpacks it at run time.

The result is a single self-contained `Mukker.exe` with no installer. Start it and it lives in the
notification area. Turn on **Settings → About → Start Mukker when you sign in** to launch it
automatically.

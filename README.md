<img src="docs/icon.png" width="128" alt="Glimpse icon">

# Glimpse

Screenshots, screen recording and annotation for the macOS menu bar. Native Swift (AppKit + SwiftUI), no third-party
dependencies.

![Annotation editor](docs/editor.png)

[![Watch the Glimpse launch video](docs/launch-poster.png)](docs/launch.mp4)

▶ **[Watch the 25-second launch video](docs/launch.mp4)** — the interface in it is rendered from the app's own windows.

## What it does

- Capture an area, a window or the whole screen; repeat the previous area; self-timer.
- Recognise text in any part of the screen (OCR, English + Russian) straight to the clipboard.
- Record an area of the screen to MP4, optionally with click highlights and a webcam bubble; trim it and export a GIF.
- Annotate: arrows, shapes, pencil, highlighter, text, numbered counters, pixelation, gradient backgrounds.
- Every capture waits in a scrollable list in the corner until you close it — copy, save, drag out, pin or edit.
- Pin a screenshot on top of all windows; hide desktop icons for a clean shot.

## Requirements

- macOS 15 or later
- Xcode or the Xcode command line tools (Swift 5.9+)

## Download

**[Download Glimpse (.dmg)](https://github.com/X6TXY/glimpse/releases/latest)** — universal, runs on Apple Silicon and Intel Macs.

1. Open the `.dmg` and drag **Glimpse** into **Applications**.
2. Launch it. The app is not notarized by Apple, so the first time macOS says it *"cannot be opened because Apple
   could not verify it"*. Click **Done**, then open **System Settings → Privacy & Security**, scroll down and click
   **Open Anyway** next to Glimpse. This is needed only once.
3. Grant the permission it asks for (see *First launch* below).

Prefer the terminal? This does the same as step 2:

```bash
xattr -dr com.apple.quarantine /Applications/Glimpse.app
```

## Build from source

```bash
git clone https://github.com/X6TXY/glimpse.git
cd glimpse
./Scripts/setup-signing.sh   # once, recommended — see below
./build.sh                   # produces build/Glimpse.app
open build/Glimpse.app
```

Leave the app in `build/` or copy it to `/Applications`.

### Why `setup-signing.sh`

macOS ties privacy permissions to an app's code signature. An unsigned local build gets a new signature every time it
is rebuilt, and macOS then silently forgets the Screen Recording permission. The script creates a self-signed
certificate in a private keychain in `.signing/` (git-ignored) and adds that keychain to your keychain search list so
`codesign` can use it. Your login keychain is not modified. macOS shows the certificate as "not trusted"; for local use
that does not matter.

To undo: delete `.signing/` and run

```bash
security list-keychains -d user -s $(security list-keychains -d user | grep -v glimpse-signing | tr -d '"')
```

## First launch

The first capture brings up a dialog asking for **Screen Recording**:

1. Click **Open System Settings** (Privacy & Security → Screen & System Audio Recording).
2. Turn Glimpse on.
3. Back in the dialog, click **Relaunch Glimpse** — the permission only applies after a restart.

If the toggle is on but the dialog keeps coming back, remove Glimpse from the list with "–", add it again and relaunch.

**Camera** is requested only if you turn on *Show Webcam in Recordings*.

## Capturing

Everything is in the menu-bar menu; the global shortcuts can be changed in **Settings…**.

| Shortcut | Action |
| --- | --- |
| ⇧⌘S | Capture area |
| ⌥⇧2 | Capture window |
| ⌥⇧3 | Capture fullscreen |
| ⌥⇧4 | Capture text (OCR) |
| ⌥⇧5 | Record screen / stop recording |
| ⌥⇧6 | Capture previous area |

⇧⌘S is "Save As…" in many apps — rebind it if that gets in your way.

![Shortcut settings](docs/settings.png)

**Selecting an area.** The screen dims; drag to select and the size is shown next to the selection. A plain click
takes the whole screen, Esc or right-click cancels.

![Area selection](docs/selector.png)

## The capture list

Screenshots and recordings stack up in the bottom-left corner and stay until you press ✕. The list scrolls.

<img src="docs/list.png" width="272" alt="Capture list">

| Button | Action |
| --- | --- |
| Copy | Copy the image (or the video file) |
| Save | Save to the Desktop |
| Pencil / scissors | Open the editor; the card comes back, updated, when the editor closes |
| Pin | Float the screenshot above all windows |
| ✕ | Remove from the list |

Drag a card into any app to drop the file there. Double-click opens the editor. Right-click for *Close All* and, on
recordings, *Save as GIF*. Screenshots are also copied to the clipboard automatically (can be turned off in the menu).

## Annotation editor

| Key | Tool |
| --- | --- |
| V | Select and move shapes (arrows nudge, ⇧ arrows nudge by 10, ⌫ deletes) |
| A | Arrow |
| R / O | Rectangle / ellipse (⇧ for square / circle) |
| L | Line (⇧ for straight) |
| P | Pencil |
| H | Highlighter |
| T | Text |
| C | Numbered counter |
| B | Pixelate |

Pick a colour and thickness in the toolbar; with a shape selected they restyle that shape. The **Background** menu
wraps the screenshot in a gradient with padding, rounded corners and a shadow:

![Export with background](docs/export.png)

⌘Z / ⇧⌘Z undo and redo · ⌘C copy · ⌘S save to Desktop · ↩ copy and close · Esc close.

## Recording

Press ⌥⇧5 and pick an area. The menu-bar icon becomes a red stop button with a timer — click it (or press ⌥⇧5 again)
to stop. The recording appears in the capture list.

- **Highlight Clicks in Recordings** (on by default): a ripple at every click.
- **Show Webcam in Recordings**: a round camera bubble in the corner of the recorded area; drag it wherever you like.
- **Recording editor** (double-click the card): trim the start and end, then *Save MP4*, *Save GIF* or *Copy*.

## Other things

- **Pinned screenshots:** drag to move, scroll to resize, ⌥-scroll to change opacity, double-click to close.
- **Hide Desktop Icons:** covers the icons with a copy of the wallpaper; nothing is changed in Finder.
- **Capture History:** the last 10 screenshots, to bring one back into the list.
- **Open With → Glimpse** on any image opens it in the annotation editor.

## Limitations

- Recording, the webcam bubble, click highlights and the recording editor have had little real-world testing.
- No scrolling capture, no cloud upload, no drawing on top of videos, no audio in recordings.
- Still captures go through the system `screencapture` tool.
- English-only interface.

## Development

```
Sources/Common    global hotkeys, rebindable shortcuts, motion helpers, toast
Sources/Glimpse   capture, capture list, annotation editor, recorder, recording editor
```

`./build.sh` builds and bundles. To check UI changes without Screen Recording access, render the UI offscreen:

```bash
"$(swift build -c release --show-bin-path)/Glimpse" --selftest /tmp/out   # writes PNGs with sample content
```
